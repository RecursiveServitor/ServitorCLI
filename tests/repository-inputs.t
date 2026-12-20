#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
chdir $dir or die $!;
require WorkflowCheck;
require RepositoryEvidence;
require DeliveryEvidence;
sub git { WorkflowCheck::git(@_) }
sub one {
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $code;
    return decode_json($out);
}
sub put {
    open my $fh,'>:raw',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub reject {
    my ($pattern,$code,$label) = @_;
    eval { $code->() };
    like($@,$pattern,$label);
}
mkdir '.servitor' or die $!;
my $config = {version=>1,repositories=>{map { $_=>{path=>$_,branch=>'main'} } qw(one two)}};
sub save { put('.servitor/repositories.json',encode_json($config)) }
save();
my @commit = qw(-c user.name=Tester -c user.email=test@example.invalid commit --allow-empty -qm);
for (qw(one two)) {
    git(qw(init -q -b main),$_);
    git('-C',$_,@commit,$_);
}
put('body','A shared promise.');
my $spec = one(qw(telos spec publish --title Joint --body-file body));
one(qw(project specification --adopt),$spec->{id});
my $ref = "telos:spec:$spec->{id}:1";
sub capture { RepositoryEvidence::capture($ref,[@_]) }
reject(qr/tracked Specification/,sub { capture('one') },'an untracked publication cannot supply Git provenance');
git(qw(init -q --bare -b main Joint.Specification));
my $migration = one(qw(telos spec migrate --repository Joint.Specification --branch main --operation-id import));
my $pins = capture(qw(one two));
is($pins->{snapshot}{specification}{commit},$migration->{candidate},'migrated history can supply a pin');
{
    no warnings 'redefine';
    local *File::Temp::new = sub { die "scratch unavailable\n" };
    is_deeply(capture(qw(one two)),$pins,'read-only collector can resolve Git and SQLite inputs without temporary files');
    my $input = 'z' x 300_000;
    my ($status,$output,$error) = WorkflowCheck::command($input,$^X,'-e','print scalar <STDIN>; print STDERR "diagnostic"; exit 7');
    is($status,7 << 8,'memory streams preserve exit status');
    is($error,'diagnostic','command diagnostics stay separate');
    ok($output eq $input,'large input and output survive without a writable directory');
}
isnt(capture('one')->{candidate},$pins->{candidate},'repository membership is part of candidate identity');
reject(qr/Unknown repository/,sub { capture('other') },'workflow cannot choose an undeclared repository');
reject(qr/distinct/,sub { capture(qw(one one)) },'reject duplicate selection');
{
    local $config->{repositories}{two}{path} = 'one';
    save();
    reject(qr/Duplicate repository/,sub { capture(qw(one two)) },'aliases do not create two repositories');
}
{
    local $config->{repositories}{one}{push} = 'origin';
    save();
    reject(qr/Unknown field/,sub { capture('one') },'membership cannot request permission to push');
}
save();
my $stage = {executor_profile=>'default',include_history=>1,recovery=>{read_only=>1},
    outcomes=>{verified=>'close',incomplete=>'repeat',repair=>'return',unresolved=>'end'},
    delivery_check=>{kind=>'git_repositories',obligations=>['joint'],joint_obligations=>['joint'],
        repositories=>[qw(one two)],followups=>1}};
DeliveryEvidence::validate($stage);
{
    local $stage->{delivery_check}{joint_obligations} = ['other'];
    reject(qr/joint obligations/,sub { DeliveryEvidence::validate($stage) },'joint check must name an assigned obligation');
}
{
    local $stage->{delivery_check}{joint_obligations} = undef;
    reject(qr/joint obligations/,sub { DeliveryEvidence::validate($stage) },'null cannot silently disable joint coverage');
}
my $candidate = $pins->{candidate};
my $rule = {%{$stage->{delivery_check}},snapshot=>$pins->{snapshot}};
sub assess {
    my ($claims,$subject) = @_;
    my $report = {version=>1,spec=>$ref,candidate=>$subject//$candidate,observations=>[
        map { +{obligations=>['joint'],detail=>'Observed output.',outcome=>'pass',%$_} } @$claims]};
    return DeliveryEvidence::assess({%$stage,visit=>'inspect',delivery_check=>$rule,
        history=>[{source=>'submit',operation_id=>'submission',refs=>{candidate=>$candidate}}],
        initial_refs=>{spec=>$ref},result=>{outcome=>'verified',refs=>{verification=>encode_json($report)}}});
}
my $joint = [{repositories=>[qw(one two)],snapshot=>{forged=>1}}];
my $ok = assess($joint);
is($ok->{edge},'close','exact joint verification passes');
is_deeply($ok->{delivery_receipt}{snapshot},$pins->{snapshot},'never take pins from the verifier');
is(assess($joint,'repositories:another')->{edge},'repeat','cannot substitute a different submission');
for my $bad ([],['one'],[qw(one one two)],[qw(one two other)],undef,'two') {
    is(assess([{repositories=>$bad}])->{edge},'repeat','reject malformed or incomplete repository coverage');
}
is(assess([{repositories=>['one']},{repositories=>['two']}])->{edge},'repeat',
    'independent observations do not demonstrate integration');
is(assess([{}])->{edge},'repeat','a required joint claim must be explicit');
{
    local $rule->{joint_obligations} = [];
    is_deeply(assess([{}])->{delivery_receipt}{repository_scope},[{index=>0,repositories=>[qw(one two)]}],
        'otherwise an unscoped observation depends on every member');
}
{
    my %legacy = %{$ok->{delivery_receipt}};
    delete $legacy{observations};
    is(RepositoryEvidence::review(\%legacy)->{observations}[0]{applicability},'unchanged',
        'verified receipts with legacy scopes still apply');
    $legacy{status} = 'unresolved';
    is(RepositoryEvidence::review(\%legacy)->{observations}[0]{applicability},'recheck',
        'a missing outcome never implies a pass on a failed delivery');
}
my $mixed = [{repositories=>['one']},{repositories=>[qw(one two)],outcome=>'fail'}];
my $failed = assess($mixed);
is($failed->{edge},'return','a failed joint check overrides a claimed pass');
my $check = $failed->{delivery_receipt};
is($check->{observations}[1]{outcome},'fail','failed joint outcome stays visible');
my $review = RepositoryEvidence::review($check);
is($review->{applicability},'recheck','an unchanged pair cannot promote a failed result');
is_deeply([map { $_->{applicability} } @{$review->{observations}}],[qw(unchanged recheck)],
    'only passing findings remain applicable');
for my $malformed (['one','two','three'],['one','one'],undef) {
    my $answer = assess([@$mixed,{repositories=>$malformed}]);
    is($answer->{edge},'return','bad scope cannot hide the failure');
    ok(!exists $answer->{delivery_receipt}{observations},'bad scope confers no reusable finding');
}
git(qw(-C two),@commit,'later');
ok(!exists assess($mixed)->{delivery_receipt}{observations},'a stale review supplies no new credit');
is(assess($joint)->{edge},'return','movement during a review requires a fresh candidate');
is_deeply($ok->{delivery_receipt}{snapshot},$pins->{snapshot},'later changes leave prepared inputs intact');
done_testing;
