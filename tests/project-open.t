#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowCheck ();
use TelosObligations ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/owner-state";
chdir $dir or die $!;
sub put {
    my ($path,$body,$exec) = @_;
    open my $fh,'>:raw',$path or die "$path: $!";
    print {$fh} ref $body ? encode_json($body) : encode_utf8($body);
    close $fh or die $!;
    chmod 0700,$path or die $! if $exec;
}
sub git {
    my $out = WorkflowCheck::git(qw(-c user.name=Trial -c user.email=trial@example.invalid),@_);
    chomp $out;
    return $out;
}
sub one {
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $code;
    return decode_json($out);
}
sub open_project { one(qw(project open),@_) }
sub reject {
    my ($why,@args) = @_;
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,qw(project open),@args);
    ok($code && !length $out && $err =~ $why,"@args rejected") or diag $out,$err;
}
put('adapter',qq{#!/bin/sh\ntouch "$dir/invoked"\nexit 88\n},1);
one(qw(workspace init --provider first --executable adapter --subscription));
git(qw(init -q -b main publisher));
git(qw(init -q -b main --bare Payout.Specification.git));
for my $member (qw(service client)) {
    git(qw(init -q -b main),$member);
    git('-C',$member,qw(commit --allow-empty -qm Start));
}
chdir 'publisher' or die $!;
mkdir '.servitor' or die $!;
put('.servitor/repositories.json',{version=>1,repositories=>{
    client=>{path=>'../client',branch=>'main',repair_paths=>['amount.txt']},
    service=>{path=>'../service',branch=>'main'}}});
one(qw(telos spec track --repository ../Payout.Specification.git --branch main));
my $root = one(qw(project specification));
my ($id,$spec) = @$root{qw(project_id spec_id)};
reject(qr/no published specification/,'.');
reject(qr/no readable publication/,'../Payout.Specification.git');
my $text = "Beløb €19.90\n";
put('body',$text);
one(qw(telos spec publish --title Payout --draft-id),$spec,qw(--body-file body --operation-id publish));
my $decl = one(qw(project repositories --portable));
is_deeply($decl,{version=>1,project_id=>$id,spec_id=>$spec,repositories=>[qw(client service)]},
    'portable membership omits paths, branches and repair permissions');
chdir $dir or die $!;
git(qw(clone -q Payout.Specification.git Payout.Specification));
my $manifest = 'Payout.Specification/project-repositories.json';
put($manifest,$decl);
git(qw(-C Payout.Specification add project-repositories.json));
git(qw(-C Payout.Specification commit -qm Membership));
git(qw(-C Payout.Specification push -q origin main));
my $local = open_project('publisher');
is($local->{layout},'tracked','open publisher via the tracked branch');
is($local->{project_id},$id,'publisher binds the same identity');
is_deeply($local->{unresolved},[qw(client service)],'reads names from Git without taking local grants');
chdir 'publisher' or die $!;
one(qw(telos spec export --root specification));
chdir $dir or die $!;
my $owner = open_project(qw(Payout.Specification.git --replace --repository client=client --repository service=service --show));
is($owner->{layout},'bare','direct access to the publication repository');
is($owner->{snapshot}{body},$text,'offline reader sees exact Markdown');
is($owner->{executor}{selected}{provider},'first','original Workspace provider');
is($owner->{commit},git(qw(-C Payout.Specification rev-parse HEAD)),'bare read pinned to the member declaration commit');
git(qw(init -q -b main linked));
chdir 'linked' or die $!;
one(qw(project specification --link ../Payout.Specification));
chdir $dir or die $!;
my $ui = encode_utf8('Søndag UI');
git(qw(clone -q client),$ui);
git('-C',$ui,qw(branch review));
git(qw(clone -q service api));
my $state = "$dir/independent";
$ENV{XDG_STATE_HOME} = $state;
my @ws = qw(--workspace independent);
my @retry = (@ws,'--id',$id);
reject(qr/workspace init/,@ws,'Payout.Specification');
one(qw(workspace init --name independent --provider second --executable adapter --model local));
is_deeply(open_project(@ws,'--list'),[],'independent registry');
{
    local $ENV{SERVITOR_RUN_ID} = 'executor';
    reject(qr/operator context/,@ws,'Payout.Specification');
}
reject(qr/Unknown Workspace Project/,@retry);
reject(qr/No portable specification/,@ws,'api');
my $fresh = open_project(@ws,'Payout.Specification','--show');
is($fresh->{project_id},$id,'stable Project identity');
is_deeply($fresh->{snapshot},$owner->{snapshot},'identical snapshot without publisher ledger');
is_deeply($fresh->{unresolved},[qw(client service)],'no checkout inferred from siblings');
is_deeply($fresh->{executor}{selected},{provider=>'second',model=>'local'},'uses local profile without a grant');
ok($fresh->{read_only} && $fresh->{approval} eq 'unverified','no imported authority');
# Two operators can bind disjoint members at the same time.
my @children;
for my $args (['--repository',"client=$ui",qw(--branch client=review)],[qw(--repository service=api)]) {
    my $pid = fork() // die $!;
    if (!$pid) {
        open STDOUT,'>','/dev/null' or die $!;
        exec $cli,qw(project open),@retry,@$args or die $!;
    }
    push @children,$pid;
}
for my $pid (@children) {
    waitpid($pid,0);
    is($?,0,'concurrent mapping succeeded');
}
my $mapped = open_project(@retry);
is_deeply($mapped->{unresolved},[],'mapped both implementations');
is($mapped->{repositories}{client}{path},"$dir/Søndag UI",'local Unicode directory');
is($mapped->{repositories}{client}{branch},'review','local branch');
is($mapped->{repositories}{service}{commit},$owner->{repositories}{service}{commit},'independent clone, identical commit');
my $index = "$dir/config/servitor/workspaces/independent/.servitor/projects.json";
my $inode = (stat $index)[1];
is_deeply(open_project(@retry,'--expect-commit',"client=$mapped->{repositories}{client}{commit}"),$mapped,
    'exact tip guard accepts existing mapping');
reject(qr/expected commit/,@retry,qw(--branch client=main --expect-commit), 'client='.('0' x 40));
reject(qr/Expected distinct/,@retry,qw(--expect-commit client=bad --expect-commit client=bad));
reject(qr/Undeclared/,@retry,qw(--expect-commit service2=bad));
is((stat $index)[1],$inode,'rejected guard does not change saved bindings');
chdir 'api' or die $!;
is_deeply(open_project(@retry),$mapped,'reopen by ID from another directory');
is((stat $index)[1],$inode,'unchanged replay leaves the registry intact');
chdir $dir or die $!;
reject(qr/Undeclared/,@retry,qw(--repository extra=api));
reject(qr/Duplicate repository/,@retry,qw(--repository service=api --repository client=api --branch client=main));
reject(qr{Cannot resolve branch refs/heads/missing for implementation repository 'client'},@retry,qw(--branch client=missing));
is_deeply(open_project(@retry),$mapped,'a missing implementation branch preserves the saved mapping');
reject(qr/Unknown executor profile/,@retry,qw(--profile unknown));
reject(qr/different Project source/i,@ws,'linked');
is_deeply(open_project(@retry),$mapped,'all rejected updates left bindings intact');
git('-C',$ui,qw(switch -q review));
git('-C',$ui,qw(commit -qm Advance --allow-empty));
my $refresh = open_project(@retry);
isnt($refresh->{repositories}{client}{commit},$mapped->{repositories}{client}{commit},'head refreshed');
is_deeply($refresh->{repositories}{service},$mapped->{repositories}{service},'unchanged sibling');
is_deeply(open_project('--id',$id,'--show'),$owner,'other Workspace unchanged');
is(git(qw(-C Payout.Specification status --porcelain)),'','specification checkout untouched');
is(git('-C',$ui,qw(status --porcelain)),'','implementation checkout untouched');
ok(!-e $state && !-e 'invoked','no runtime, approval ledger or provider launch');
my $executors = "$dir/config/servitor/workspaces/independent/.servitor/executors.json";
put($executors,{version=>1,executors=>{telos=>{providers=>[{provider=>'second'}]},
    review=>{providers=>[{provider=>'absent'},{provider=>'second',effort=>'low'}]}}});
my $profile = open_project(@retry,qw(--profile review));
is($profile->{executor}{selected}{effort},'low','alternate local profile and fallback');
is(open_project(@retry)->{executor}{profile},'review','profile choice persisted');
is(open_project(@ws,'--list')->[0]{project_id},$id,'list registered Project');
for my $bad (undef, {%$decl,spec_id=>'wrong'}, {%$decl,providers=>['second']},
        {%$decl,repositories=>['client','client']}, {%$decl,repositories=>['../client']}) {
    put($manifest,$bad // 'null');
    reject(qr/manifest|project-repositories|distinct repository/,@retry);
}
unlink $manifest or die $!;
reject(qr/manifest removed/,@retry);
symlink '../publisher/.servitor/repositories.json',$manifest or die $!;
reject(qr/regular file/,@retry);
unlink $manifest or die $!;
put($manifest,$decl);
put('Payout.Specification/project.md','Unpublished');
reject(qr/digest mismatch/,@retry);
my $doc = {%{$fresh->{snapshot}}};
delete $doc->{digest};
sub edit {
    my ($change) = @_;
    my $next = {%$doc,%$change};
    put('Payout.Specification/project.md',$next->{body});
    my $digest = 'sha256:'.TelosObligations::digest($next);
    delete $next->{body};
    put('Payout.Specification/specification.json',{%$next,version=>1,digest=>$digest});
}
edit({body=>'Conflicting draft'});
reject(qr/Conflicting content/,@retry);
edit({project_id=>'foreign'});
unlink $manifest or die $!;
reject(qr/identity changed/,@retry);
git(qw(-C Payout.Specification restore .));
is(open_project(@ws,qw(linked --replace))->{layout},'linked','follow explicit implementation link');
my $embedded = open_project(@ws,qw(publisher --replace));
is($embedded->{layout},'embedded','embedded layout');
is($embedded->{membership},'local','legacy snapshot has local membership');
is_deeply($embedded->{repositories},{},'ignores publisher registry on disk');
is(open_project(@retry,qw(--repository client=client))->{repositories}{client}{branch},'main','local-only mapping');
open_project(@ws,qw(Payout.Specification --replace));
edit({revision=>2,body=>'Updated text'});
is(open_project(@retry)->{revision},2,'refresh a newer revision');
git(qw(-C Payout.Specification restore .));
reject(qr/Older specification revision/,@retry);
is(open_project(@ws,'--list')->[0]{revision},2,'failed refresh preserves latest observation');
done_testing();
