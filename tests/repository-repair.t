#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use Encode qw(encode_utf8);

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
chdir $dir or die $!;
require RepositoryRepair;
sub reject {
    my ($pattern,$code,$label) = @_;
    eval { $code->() };
    like($@,$pattern,$label);
}
sub put {
    open my $fh,'>:raw',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub git { SpecificationGit::git({},'',@_) }
mkdir '.servitor' or die $!;
for my $paths ([],{},[1],[''],['a/../b'],['/path'],['.git/config'],['.servitor/resources.json'],['*.txt']) {
    put('.servitor/repositories.json',encode_json({version=>1,repositories=>{
        client=>{path=>'repo',branch=>'main',repair_paths=>$paths}}}));
    reject(qr/explicit repair paths/,sub { RepositoryEvidence::registry() },'only concrete relative repair paths');
}

git(qw(init -q -b main repo));
mkdir 'repo/src' or die $!;
put('repo/src/file',encode_utf8("repeat repeat \x{e5}\n\n"));
chmod 0755,'repo/src/file' or die $!;
put('repo/binary',"one\0two");
symlink 'src/file','repo/link' or die $!;
git(qw(-C repo add .));
my @commit = qw(-C repo -c user.name=Tester -c user.email=test@example.invalid commit -qm);
git(@commit,'fixture');
my $target = SpecificationGit::target('repo','main',0);
my $base = SpecificationGit::head($target);
my $edit = {path=>'src/file',before=>"\x{e5}",after=>"\x{f8}"};
sub prepare { RepositoryRepair::prepare($target,$base,{%$edit,@_}) }
reject(qr/one exact match/,sub { prepare(before=>'repeat') },'ambiguous substitution');
reject(qr/regular file/,sub { prepare(path=>'link') },'no symlink edits');
reject(qr/text file/,sub { prepare(path=>'binary') },'no binary edits');
reject(qr/Overlapping/,sub {
    RepositoryRepair::prepare($target,$base,$edit,{%$edit,before=>" \x{e5}"});
},'reject overlapping regions in the original UTF-8 blob');
reject(qr/no change/,sub {
    RepositoryRepair::prepare($target,$base,{%$edit,before=>"repeat repeat ",after=>"repeat repeat \x{e5}"},
        {%$edit,after=>''});
},'reject a batch cancelling its own changes');
my ($mode,$bytes) = prepare();
is($mode,'100755','preserve executable mode');
is($bytes,encode_utf8("repeat repeat \x{f8}\n\n"),'UTF-8 replacement retains trailing newlines');
my $marker = 'refs/servitor/repairs/test';
sub land { RepositoryRepair::apply($target,$base,$edit->{path},$mode,$bytes,$marker,'Fixture') }
reject(qr/checked out/,sub { land() },'cannot move a checked-out branch');
git(@commit,'concurrent','--allow-empty');
my $advanced = SpecificationGit::head($target);
git(qw(-C repo switch -q --detach));
reject(qr/Git command failed/,sub { land() },'concurrent writer wins even after preparation');
is(SpecificationGit::head($target),$advanced,'no clobber');
is(git(qw(-C repo for-each-ref),$marker),'','failed update creates no operation receipt');
git(qw(-C repo branch -f main),$base);
git(qw(-C repo update-ref),$marker,$advanced);
reject(qr/Git command failed/,sub { land() },'existing operation marker blocks both writes');
is(SpecificationGit::head($target),$base,'branch cannot advance without marker');

# Authorization comes from the two applied transitions of this instance.
my $json = JSON::PP->new->canonical;
my $initial = {requested_work=>'telos:work:request:1',work_request=>'{"kind":"correction"}'};
my $receipt = {kind=>'git_repositories',status=>'repair',requested_work=>$initial->{requested_work},
    candidate=>'pair',observations=>[{index=>0,outcome=>'fail'}],repository_scope=>[{repositories=>['client']}]};
my $proposal = {candidate=>'pair',edit=>'literal'};
my @history = ({operation_id=>'check',sequence=>1,refs=>{delivery=>$json->encode($receipt)}},
    {operation_id=>'attempt',sequence=>2,refs=>$proposal});
my %common = (instance=>'test',policy_digest=>'policy',authorization_id=>'run');
my %actions = map { $_->{operation_id} => {id=>$_->{operation_id},state=>'applied',instance=>'test',
    sequence=>$_->{sequence}-1,data=>{%common,initial_refs=>$initial,transition=>$_,scheduled=>1}} } @history;
my $review = $actions{check}{data};
$review->{delivery_receipt} = $receipt;
$review->{delivery_check}{selective_reverification} = {client=>['client']};
$review->{repair_grants}{client} = 'grant';
$actions{attempt}{data}{result}{refs} = $proposal;
sub intent {
    my $data = {%common,effect=>{target=>'client',candidate=>'pair',inputs=>{edit=>'literal'}}};
    RepositoryRepair::bind($data,$initial,\@history,sub { $actions{$_[0]} });
    return $data->{effect};
}
is(intent()->{repair}{review},'check','trusted failure is bound');
{
    require RepositoryRepairSet;
    my $data = {%common,effect=>{target=>'implementation',repositories=>[qw(service client)],candidate=>'pair',
        inputs=>{edit=>encode_json({service=>[$edit],client=>[$edit]})}}};
    local $proposal->{edit} = $data->{effect}{inputs}{edit};
    local $review->{repair_grants}{service} = 'second';
    my $bind = sub { RepositoryRepairSet::bind($data,$initial,\@history,sub { $actions{$_[0]} }) };
    reject(qr/failed check for 'service'/,$bind,'a client failure cannot authorize a service edit');
    local $data->{effect}{repositories} = ['client'];
    reject(qr/outside repair policy/,$bind,'the workflow must allow every proposed repository');
}
{
    local $initial->{work_request} = '{"kind":"investigation"}';
    reject(qr/correction Work/,sub { intent() },'investigation grants no repair');
}
{
    local $review->{repair_grants} = {};
    reject(qr/No Project repair grant/,sub { intent() },'no implicit grant');
}
{
    local $review->{authorization_id} = 'other';
    reject(qr/Untrusted/,sub { intent() },'no cross-Run repair');
}
{
    local $actions{attempt}{state} = 'failed';
    reject(qr/Untrusted/,sub { intent() },'unapplied proposal');
}
{
    local $receipt->{repository_scope}[0]{repositories} = ['client','service'];
    local $history[0]{refs}{delivery} = $json->encode($receipt);
    reject(qr/failed check/,sub { intent() },'joint failure alone cannot select a repair target');
}
{
    local $history[0]{refs}{delivery} = 'invented';
    reject(qr/failed check/,sub { intent() },'forged delivery');
}
done_testing;
