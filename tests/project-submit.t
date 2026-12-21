#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8 decode_utf8);
use Digest::SHA ();
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use lib "$FindBin::Bin";
use ProjectFixture;
use TelosObligations ();
use WorkflowCheck ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
my $sqlite = install_fixture();

sub reject {
    my ($why,@args) = @_;
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@args);
    ok($code && !length $out && $err =~ $why,"@args rejected") or diag $out,$err;
}
my ($help_status,$help) = WorkflowCheck::command('',$cli,qw(project submit --help));
is($help_status,0,'help before initializing a Workspace');
like($help,qr/--accept-revision N/,'explains revision choice');
like($help,qr/--diff/,'documents the read-only comparison');
one(qw(workspace init --name lab --provider interviewer --executable interviewer --subscription));
WorkflowCheck::git(qw(init -q -b main Ledger));
WorkflowCheck::git(qw(init -q --bare -b main Ledger.Specification.git));
chdir 'Ledger' or die $!;
one(qw(telos spec track --repository ../Ledger.Specification.git --branch main));
my $root = one(qw(project specification));
my ($pid,$spec) = @$root{qw(project_id spec_id)};
sub publish {
    my ($base,$body) = @_;
    put('body',$body);
    one(qw(telos spec publish --operation-id),"update-$base",qw(--body-file body),
        $base ? ('--id',$spec,'--expected',$base) : ('--title','Ledger','--draft-id',$spec));
}
publish(0,"Original €19.89\n");
my @open = qw(project open --workspace lab ../Ledger.Specification.git);
one(@open);
my @talk = qw(workspace telos --name lab --id);
my @submit = qw(project submit --workspace lab --from);
my @change = (@submit,'change');
sub difference {
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@change,'--diff');
    die $err if $code;
    return decode_utf8($out);
}
my $plain = one(@talk,'plain','No Project');
one(@talk,'plain','--expected',$plain->{sequence},'--save');
reject(qr/--project/,@submit,'plain');
my $draft = one(@talk,qw(change --project),$pid,'Private question');
reject(qr/Save the Workspace brief/,@change);
reject(qr/Save the Workspace brief/,@change,'--diff');
one(@talk,'change','--expected',$draft->{sequence},'--save');
my $saved = one(@talk,'change','--show');
reject(qr/one positive/,@change,qw(--accept-revision 0));
reject(qr/--diff alone/,@change,qw(--diff --accept-revision 1));
reject(qr/--diff alone/,@change,qw(--preview --diff));
reject(qr/one positive/,@change,qw(--accept-revision 1 --accept-revision 2));
{ local $ENV{SERVITOR_RUN_ID} = 'executor'; reject(qr/operator context/,@change) }
chdir $dir or die $!;
WorkflowCheck::git(qw(clone -q Ledger.Specification.git portable));
chdir 'portable' or die $!;
reject(qr/publishing Project/,@change);
reject(qr/publishing Project/,@change,'--diff');
reject(qr/published Project specification \(portable\)/,qw(telos spec diff --from 1));
chdir $dir or die $!;
# Even a well-formed portable document with a valid content digest must
# match both publishing identities and the recorded revision.
for my $field (qw(project_id spec_id body)) {
    my $name = "alternate-$field";
    my %doc = %{$saved->{project}{snapshot}};
    $doc{$field} = $field eq 'body' ? "Other text\n" : 'abcdef01-2345-4678-9012-abcdefabcdef';
    delete $doc{digest};
    $doc{digest} = 'sha256:'.TelosObligations::digest(\%doc);
    put('portable/project.md',delete $doc{body});
    put('portable/specification.json',{%doc,version=>1});
    one(qw(workspace init --name),$name,qw(--provider interviewer --executable interviewer --subscription));
    one(qw(project open portable --workspace),$name);
    my @source = (qw(workspace telos --name),$name,qw(--id example));
    my $edit = one(@source,'--project',$doc{project_id},'Change');
    one(@source,'--expected',$edit->{sequence},'--save');
    chdir 'Ledger' or die $!;
    reject($field eq 'body' ? qr/differs from the local publication/ : qr/conflicts with the local Project/,
        qw(project submit --from example --accept-revision 1 --workspace),$name);
    chdir $dir or die $!;
}
chdir 'Ledger' or die $!;
my $preview = one(@change,'--preview');
is($preview->{status},'ready','original discussion matches');
is_deeply($preview->{changes},{decisions=>[],technical=>[],contracts=>[]},'no changes on the same publication');
like(difference(),qr/No changes/,'same revision is explicit in the terminal');
is($preview->{brief},"# Café\n\nPay €19.90.\n",'exact saved Markdown');
is($preview->{discussion}{project_id},$pid,'Project identity');
is($preview->{discussion}{spec_id},$spec,'specification identity');
publish(1,"Intermediate €19.91\n");
sub state_digests {
    my %hash;
    for my $file (glob("$dir/state/servitor/*.sqlite3"),"$dir/config/servitor/workspaces/lab/.servitor/projects.json") {
        open my $fh,'<:raw',$file or die $!;
        $hash{$file} = Digest::SHA->new(256)->addfile($fh)->hexdigest;
    }
    return \%hash;
}
my $prior_state = state_digests();
my $next = one(@change,'--preview');
is($next->{status},'revision_changed','advance shown');
is_deeply($next->{changes}{narrative},{before=>"Original €19.89\n",after=>"Intermediate €19.91\n"},
    'changed narrative uses exact endpoints');
my $text = difference();
like($text,qr/^-Original €19\.89\n\+Intermediate €19\.91$/m,'readable Unicode diff');
unlike($text,qr/Private question|Café|Pay €19\.90/,'comparison excludes the brief and private transcript');
is(difference(),$text,'no temporary names or timestamps');
my @diff = qw(telos spec diff --from 1 --to 2);
my $direct = one(@diff,'--json');
is_deeply($direct->{changes},$next->{changes},'direct comparison agrees with publisher preview');
is_deeply([@$direct{qw(project_id spec_id from_revision to_revision)}],[$pid,$spec,1,2],'exact publication endpoints');
is_deeply(one(qw(telos spec diff --from 1 --json)),$direct,'target defaults to current publication');
my ($exit,$patch,$error) = WorkflowCheck::command('',$cli,@diff);
is($exit,0,'differences are successful') or diag $error;
is(decode_utf8($patch),$text =~ s/discussion revision/published revision/r,'same patch with publication labels');
reject(qr/Missing --from/,qw(telos spec diff --to 2));
reject(qr/Invalid --from/,qw(telos spec diff --from 0));
reject(qr/Invalid --to/,qw(telos spec diff --from 1 --to 2.5));
reject(qr/--from only once/,@diff,qw(--from 1));
reject(qr/--to only once/,@diff,qw(--to 2));
reject(qr/No published revision 3/,qw(telos spec diff --from 1 --to 3 --json));
reject(qr/--from must not exceed --to/,qw(telos spec diff --from 2 --to 1));
is_deeply(state_digests(),$prior_state,'read-only comparisons leave ledgers and Workspace registry byte-identical');
is($next->{discussion}{body},"Original €19.89\n",'pinned discussion');
is($next->{current}{body},"Intermediate €19.91\n",'publisher snapshot');
sub stale {
    my ($rev,@args) = @_;
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@change,@args);
    is($code,3<<8,'explicit choice required');
    is(decode_json($out)->{current_revision},$rev,'current revision');
    is_deeply(decode_json($out)->{changes},one(@change,'--preview')->{changes},'refusal carries the same changes');
    like($err,qr/--accept-revision $rev/,'specific recovery command');
    like($err,qr/project open --workspace lab --id $pid\nThen run servitor workspace telos --name lab --from change/,
        'offers the original brief for a fresh discussion');
}
stale(2);
my $latest = "Mask long payout references. Display HARBOUR-0073 as …0073.\n";
publish(2,$latest);
stale(3,qw(--accept-revision 2));
my $across = difference();
like($across,qr/discussion revision 1 .* published revision 3/,'compares across skipped revisions');
like($across,qr/^-Original €19\.89\n\+Mask long payout references/m,'uses discussion as base');
unlike($across,qr/Intermediate/,'no intervening text in endpoint comparison');
# Simulate a branch rewind in the disposable publisher between preview and intake.
my @git = qw(--git-dir=../Ledger.Specification.git);
chomp(my $tip = WorkflowCheck::git(@git,qw(rev-parse main)));
WorkflowCheck::git(@git,qw(update-ref refs/heads/main main^),$tip);
reject(qr/branch history was replaced/,@change,qw(--accept-revision 3));
WorkflowCheck::git(@git,qw(update-ref refs/heads/main),$tip);
one(qw(init --provider writer --subscription --executable ../writer));
my @accepted = (@change,qw(--accept-revision 3));
rename '.servitor/run-defaults.json','defaults' or die $!;
reject(qr/Project Run grants/,@accepted);
put('.servitor/run-defaults.json',{version=>1,grants=>{}});
reject(qr/Project Run grants/,@accepted);
rename 'defaults','.servitor/run-defaults.json' or die $!;
is(scalar rows(qw(authorization list)),0,'no Project spending authority created by rejected submissions');
is(scalar rows(qw(workflow instance list)),0,'no Project interviews');
my ($submitted,$concurrent) = concurrent(@accepted);
is_deeply($submitted,$concurrent,'concurrent submissions converge');
is($submitted->{status},'submitted','submitted to existing Project');
isnt($submitted->{authorization_id},$saved->{authorization_id},'independent Project Run');
is_deeply(one(@change),$submitted,'replay without a second acceptance');
is_deeply(one(@accepted),$submitted,'exact replay');
my @runs = rows(qw(authorization list));
is(scalar @runs,1,'one Run');
is($runs[0]{source}{spec},"telos:spec:$spec:3",'Run pins accepted revision');
is_deeply($runs[0]{source}{grants}{subscription}{providers},['writer'],'Project grants');
my @instances = rows(qw(workflow instance list));
is(scalar @instances,1,'one interview');
my $refs = $instances[0]{refs};
is($refs->{base_body},$latest,'accepted body');
is($refs->{brief},$saved->{draft},'saved brief transferred intact');
is($refs->{discussion_digest},$next->{discussion}{digest},'provenance retained');
unlike(encode_json($refs),qr/Private question|interviewer|workspace_project|Original/,'no private context');
ok(!-e "$dir/launched",'no inline dispatch');
my $writer = until_event('successor_started')->{detail};
until_event('decision_requested');
my $q = one(qw(workflow decision list --id),$writer,'--open');
my $expected = $saved->{draft}.$latest;
is($q->{request}{preview},$expected,'writer receives both saved change and newer independent requirement');
is(one(qw(workflow instance list --id),$writer)->{authorization_id},$submitted->{authorization_id},
    'writer inherits the Project Run');
is(one('step')->{status},'idle','controller waits for approval');
is_deeply(one(qw(workflow decision list --id),$writer,'--open'),$q,'same review remains open');
is(WorkflowCheck::git(@git,qw(rev-parse main)),"$tip\n",'Git remains at the accepted base');
is(one(qw(project specification))->{current_revision},3,'still unpublished');
put('answer',{expected=>$q->{visit},subject=>$q->{request}{subject},operation_id=>'accepted',choice=>'approve'});
one(qw(workflow decision respond --id),$q->{id},qw(--file answer));
until_event('effect_receipt');
is(one(qw(project specification))->{current_revision},4,'approval publishes revision four');
is(WorkflowCheck::git(@git,qw(show main:project.md)),encode_utf8($expected),'Git matches reviewed Markdown');
is(one(qw(telos spec show --id),$spec,qw(--revision 4))->{body},$expected,'local publication matches review');
until_event('transition_receipt');
is(one(qw(workflow instance list --id),$writer)->{state},'published','writer reaches published state');
my $recorded = one(@change,'--preview');
is($recorded->{status},'recorded','preview recognizes recorded Run');
like(difference(),qr/discussion revision 1 .* published revision 4\nAlready submitted against revision 3/,
    'distinguishes discussion, recorded target and current publication');
is($recorded->{target_revision},3,'preview reports original submission revision');
is($recorded->{current_revision},4,'preview shows publication has advanced');
is_deeply(one(@diff,'--json'),$direct,'historical endpoints remain stable after publication');
is_deeply(one(qw(telos spec diff --from 1 --json))->{changes},$recorded->{changes},
    'default target follows publication past the recorded submission');
is(one(@change)->{target_revision},3,'replay after approval stays pinned');
reject(qr/Already submitted/,@change,qw(--accept-revision 4));

# Lose the response after creating the measured Run, then publish again
# before recovering the missing workflow. No additional acceptance is due.
is(one(@open,'--show')->{snapshot}{body},$expected,'reopen reads the reviewed revision');
is_deeply(one(@talk,'change','--show'),$saved,'reopening preserves the original conversation');
my $new = one(@talk,qw(recover --project),$pid,'More');
one(@talk,'recover','--expected',$new->{sequence},'--save');
my @recover = (@submit,'recover');
{
    local @ENV{qw(PATH SQLITE DB_SUFFIX MATCH)} = ("$dir/cut:$ENV{PATH}",$sqlite,'runs.sqlite3','INSERT INTO authorization_events');
    my ($code,undef,$err) = WorkflowCheck::command('',$cli,@recover);
    ok($code && -e "$dir/cut/runs.sqlite3",'interrupted after Run commit') or diag $err;
}
is(scalar rows(qw(authorization list)),2,'one more Run on matching revision');
publish(4,"Later\n");
my $again = one(@recover);
is($again->{target_revision},4,'recovered original accepted target');
is($again->{current_revision},5,'also reports current publication');
is(one(qw(workflow instance list --id),$again->{brief_id})->{refs}{base_revision},4,'recovered workflow pins original revision');
is(scalar rows(qw(authorization list)),2,'no duplicate Run');
done_testing;
