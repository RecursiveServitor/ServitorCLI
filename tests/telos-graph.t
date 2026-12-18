#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Actualization ();
use File::Temp qw(tempdir);
use Cwd qw(getcwd);
use JSON::PP;
use Test::More;
my $cli="$FindBin::Bin/../bin/servitor";
my $root=tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME}="$root/state";
mkdir "$root/A"; mkdir "$root/B"; chdir "$root/A" or die $!;
sub row {
    open my $fh,'-|',$cli,@_ or die $!;
    my $value=decode_json(scalar <$fh>); close $fh or die "@_ failed"; return $value;
}
sub graph { row('telos','graph',@_) }
my $empty=graph();
is_deeply($empty->{nodes},[],'empty canvas');
ok(!-e "$root/state",'opening graph creates no storage');
# SQLite creates the file before committing the controller's first schema.
mkdir "$root/state" or die $!;
mkdir "$root/state/servitor" or die $!;
for my $store (qw(workflow servitor telos)) {
    open my $file,'>',"$root/state/servitor/$store.sqlite3" or die $!;
    close $file or die $!;
}
is_deeply(graph()->{nodes},[],'canvas can start before the first schema transaction commits');
ok(!-s "$root/state/servitor/workflow.sqlite3",'graph does not initialize the workflow store');
open my $text,'>','body' or die $!;print {$text} "Rules\n";close $text;
my $spec=row(qw(telos spec publish --title Lending --body-file body));
my $work=row(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file body --criteria-file body));
row(qw(telos execution create --id attempt --ref),$work->{ref});
row(qw(telos evidence add --id report --execution-id attempt --kind test --ref report-ref));
row(qw(telos work accept --id),$work->{id},qw(--expected 1 --evidence report --rationale-file body));
my $g=graph();
my %edges=map {join(' ',@{$_}{qw(from relation to)})=>1} @{$g->{edges}};
ok($edges{"telos:spec:$spec->{id}:1 derived work $work->{ref}"},'work anchored to pinned spec revision');
ok($edges{"evidence:report supports acceptance $work->{ref}"},'acceptance cites actual evidence');
is(graph('--node',$work->{ref})->{acceptance}{rationale},"Rules\n",'detail resolves acceptance');
is(graph('--node','evidence:report')->{ref},'report-ref','evidence detail resolves reference');
my $latest = row(qw(telos spec publish --id),$spec->{id},qw(--expected 1 --body-file body));
is($latest->{revision},2,'fixture publishes a new spec head');
open my $definition,'>','delivery' or die $!;
print {$definition} encode_json({
    initial=>'waiting', states=>[qw(waiting blocked done failed queued)], terminal=>[qw(done failed)],
    transitions=>[
        {name=>'fail',from=>'waiting',to=>'blocked',requires=>[]},
        {name=>'stop',from=>'waiting',to=>'failed',requires=>[]},
        {name=>'finish',from=>'blocked',to=>'done',requires=>[]},
        {name=>'queue',from=>'waiting',to=>'queued',requires=>[]},
    ],
});
close $definition;
row(qw(workflow definition publish --id projection --file delivery --expected 0));
for my $fixture (
    ['alpha',[]], ['beta',[]], ['middle',['alpha']], ['release',['middle','alpha','beta']],
    ['independent',[]], ['waiting',['independent']], ['queued',[]], ['terminal-failure',[]],
) {
    my ($id,$requires) = @$fixture;
    row(qw(workflow instance start --definition projection --revision 1 --id),$id,
        '--ref',"title=$id",'--ref','dependencies='.encode_json($requires),
        '--ref',"spec=telos:spec:$spec->{id}:1",'--ref',"brief=Brief for $id");
}
for my $id (qw(alpha beta)) {
    row(qw(workflow transition apply --name fail --expected 0 --id),$id,'--operation-id',"fail-$id");
}
row(qw(workflow transition apply --name queue --expected 0 --id queued --operation-id queue));
row(qw(workflow transition apply --name stop --expected 0 --id terminal-failure --operation-id stop-terminal));
my $projected = graph();
my %visits = map { $_->{key} => $_ } @{$projected->{nodes}};
my $release = $visits{'workflow:release'};
is($release->{state},'blocked','failed prerequisites block the downstream projection');
is($visits{'brief:alpha'}{state},'submitted','a retryable workflow keeps its brief open');
ok(!$visits{'brief:alpha'}{historical},'a retryable workflow brief stays on the current canvas');
is($visits{'workflow:terminal-failure'}{state},'failed','the workflow keeps its failure state');
is($visits{'brief:terminal-failure'}{state},'completed','a terminal failure completes the originating brief');
ok($visits{'brief:terminal-failure'}{historical},'the completed brief moves to history');
is(graph('--node','brief:terminal-failure')->{brief},'Brief for terminal-failure','the original brief is still inspectable');
is_deeply([map { $_->{key} } @{$release->{wait}{blockers}}],
    [qw(workflow:alpha workflow:beta)],'links to both root blockers once, including a redundant path');
is_deeply([map { $_->{key} } @{$release->{wait}{prerequisites}}],
    [qw(workflow:alpha workflow:beta workflow:middle)],'retains the direct recorded prerequisites');
is_deeply(graph('--node','workflow:release')->{wait},$release->{wait},'detail and canvas report the same cause');
is($visits{'workflow:waiting'}{wait}{kind},'prerequisites','ordinary upstream work is a wait');
is($visits{'workflow:queued'}{wait}{kind},'queued','a queued visit is distinguished from a prerequisite wait');
is($release->{spec_ref},"telos:spec:$spec->{id}:1",'workflow projection preserves its pinned revision');
row(qw(workflow transition apply --name finish --expected 1 --id alpha --operation-id resolve-alpha));
my ($completed_brief) = grep { $_->{key} eq 'brief:alpha' } @{graph()->{nodes}};
is($completed_brief->{state},'completed','a successful workflow also completes the brief');
ok($completed_brief->{terminal} && $completed_brief->{historical},'completed briefs use the canvas history filters');
my $after = graph('--node','workflow:release')->{wait};
is_deeply([map { $_->{key} } @{$after->{blockers}}],['workflow:beta'],'a resolved root disappears while other blockers remain');
row(qw(workflow transition apply --name finish --expected 1 --id beta --operation-id resolve-beta));
$after = graph('--node','workflow:release')->{wait};
is($after->{kind},'prerequisites','downstream work still waits for the intermediate visit');
is_deeply([map { $_->{key} } @{$after->{prerequisites}}],['workflow:middle'],'completed prerequisites are omitted from the wait explanation');
# The same names have different lifecycle meanings in the next revision.
open $definition,'>','delivery' or die $!;
print {$definition} encode_json({
    initial=>'done', states=>[qw(done blocked closed)], terminal=>[qw(blocked closed)],
    transitions=>[
        {name=>'stop',from=>'done',to=>'blocked',requires=>[]},
        {name=>'close',from=>'done',to=>'closed',requires=>[]},
    ],
});
close $definition;
row(qw(workflow definition publish --id projection --file delivery --expected 1));
for my $id (qw(active-done final-blocked final-custom)) {
    row(qw(workflow instance start --definition projection --revision 2 --id),$id);
}
row(qw(workflow transition apply --name stop --expected 0 --id final-blocked --operation-id terminal-block));
row(qw(workflow transition apply --name close --expected 0 --id final-custom --operation-id terminal-close));
my %current = map { $_->{key}=>$_ } @{graph()->{nodes}};
for my $case (
    ['active-done','active',undef,undef],
    ['final-blocked','terminal','blocked',undef],
    ['final-custom','terminal','unknown',undef],
    ['terminal-failure','terminal','failed',undef],
    ['alpha','terminal','succeeded',undef],
    ['release','active',undef,'prerequisites'],
) {
    my ($id,$lifecycle,$outcome,$obstruction)=@$case;
    my $visit=row(qw(workflow instance show --id),$id);
    my $facts=$current{"workflow:$id"}{workflow_status};
    is(!!Actualization::is_terminal($visit),!!($lifecycle eq 'terminal'),"$id uses pinned terminality in delivery");
    is_deeply([@$facts{qw(lifecycle outcome obstruction state)}],
        [$lifecycle,$outcome,$obstruction,$visit->{state}],"$id reports the visit independently of its outcome");
    is_deeply(graph('--node',"workflow:$id")->{workflow_status},$facts,"$id detail agrees with graph");
}
is($release->{workflow_status}{state},'waiting','dependency blockage retains the actual visit state');
is($release->{workflow_status}{obstruction},'blocked_prerequisite','failure differs from an ordinary prerequisite wait');
is($visits{'workflow:alpha'}{workflow_status}{lifecycle},'active','v1 blocked is active');
is($visits{'workflow:alpha'}{workflow_status}{obstruction},'blocked','v1 exposes the obstruction');
# StateDB returns decoded text, including JSON nested in a failed action.
# All four records can carry material from the operator or the executor.
row('pause');
my $label = "Caf\x{e9} \x{2014} \x{20ac}19.89";
my $failed = encode_json({
    visit=>'review',delivery_check=>{},initial_refs=>{spec_body=>$label},
    scheduled=>1,run_id=>'stopped-check',recovery_policy=>{read_only=>1},
    previous_attempts=>[{run_id=>'old-check',actual_provider=>$label}],
    investigations=>[{id=>'old-investigation',provider=>$label}],
    recovery=>{id=>'new-investigation',provider=>$label},
});
$failed =~ s/'/''/g;
system('sqlite3',"$root/state/servitor/servitor.sqlite3",
    "INSERT INTO actions(id,project,instance,sequence,state,data)
     SELECT 'unicode-review',project,'active-done',0,'failed','$failed' FROM control") == 0 or die;
# A settled check and recorded investigations are visible in the scheduler.
system('sqlite3',"$root/state/servitor/runs.sqlite3",
    "CREATE TABLE IF NOT EXISTS runs(id TEXT PRIMARY KEY,state TEXT);
     INSERT INTO runs(id,state) VALUES ('old-investigation','failed'),('new-investigation','failed'),
       ('stopped-check','stopped')") == 0 or die;
my %retried = map { $_->{key}=>$_ } @{graph()->{nodes}};
is($retried{'workflow:active-done'}{retry}{action},'unicode-review','Unicode in a pinned Spec preserves Retry');
ok($retried{'workflow:active-done'}{retry}{retest},'the settled check can be repeated');
for my $id (qw(old-check old-investigation new-investigation)) {
    is($retried{"run:$id"}{title},$label,"$id retains the Unicode label");
}
chdir "$root/B" or die $!;
my $other=graph();
isnt($other->{project},$g->{project},'storage keys separate projects');
is_deeply($other->{nodes},[],'no cross-project graph nodes');
system($cli,'telos','graph','--node',$work->{ref});
is($? >> 8,44,'cross-project detail lookup is missing');
chdir '/' or die;
done_testing();
