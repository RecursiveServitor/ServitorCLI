#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
make_path('.servitor/workflows');

sub put {
    open my $fh,'>:raw',$_[0] or die $!;
    print {$fh} $_[1] or die $!;
    close $fh or die $!;
}
sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

put('spec.md',"Pinned specification\n");
my $artifact = {
    version=>1,id=>'observe',
    definition=>{initial=>'done',states=>['done'],terminal=>['done'],transitions=>[]},
    policy=>{states=>{}},
    subscriptions=>[{id=>'quiet',event=>'project.quiescent',version=>1,inputs=>{basis=>'snapshot'}}],
};
put('.servitor/workflows/watch.json',encode_json($artifact));
sub select_watchers {
    put('.servitor/workflows.json',encode_json({version=>1,workflows=>{
        map { $_=>'.servitor/workflows/watch.json' } @_
    }}));
}
sub step {
    my $r = one('step');
    die $r->{blocker} if $r->{blocker};
    return $r->{event} // $r->{status};
}
sub receipts { rows(qw(project subscriptions)) }
sub publish { one(qw(telos spec publish --title Test --body-file spec.md)) }
select_watchers(qw(a b));
is(step(),'subscription_progress','activate before checking for work');
is(step(),'idle','no initial offer for an empty project');
publish();
one('pause');
is(step(),'idle','pause suppresses offer');
one('resume');
is(step(),'quiescence_offered','one durable offer');
is(scalar receipts(),2,'both bindings committed');
one('pause');
is(step(),'idle','pause suppresses dispatch');
one('resume');
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
make_path('cut');
symlink "$FindBin::Bin/servitor-test-sqlite",'cut/sqlite3' or die $!;
{
    local $ENV{PATH} = "$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'subscription_started',"$dir/cut-marker");
    system($cli,'step');
}
ok(-f 'cut-marker','interrupted after instance creation but before the start receipt');
is(scalar rows(qw(workflow instance list)),1,'the instance survived the interruption');
publish();
is(step(),'subscription_started','recover committed start despite new material');
is(step(),'subscription_ignored','obsolete unstarted subscriber skipped');
is(step(),'quiescence_offered','changed material wakes both subscribers');
is(step(),'subscription_started','first subscriber');
is(step(),'subscription_started','second subscriber');
is(step(),'idle','subscribers do not wake each other');
is(step(),'idle','restart remains quiet');
my @instances = rows(qw(workflow instance list));
is(scalar @instances,3,'exactly three logical starts');
is(scalar(grep { $_->{refs}{basis} =~ /^snapshot:[a-f0-9]{64}$/ } @instances),3,'immutable references');
select_watchers(qw(a b c));
is(step(),'subscription_progress','late activation');
is(step(),'quiescence_offered','current snapshot offered to late subscriber');
my $workflow = "$dir/state/servitor/workflow.sqlite3";
system($sqlite,$workflow,"CREATE TRIGGER cut BEFORE INSERT ON instances BEGIN SELECT RAISE(ABORT,'cut'); END;") == 0 or die;
is(step(),'subscription_blocked','failure after policy pin retains binding');
system($sqlite,$workflow,'DROP TRIGGER cut') == 0 or die;
my $controller = "$dir/state/servitor/servitor.sqlite3";
system($sqlite,$controller,"UPDATE workflow_subscription_receipts SET retry_at=0 WHERE state='blocked'") == 0 or die;
is(step(),'subscription_started','only late subscriber runs');
is(step(),'idle','settled');
is(scalar receipts(),5,'no duplicate bindings');
my ($ignored) = grep { $_->{state} eq 'ignored' } receipts();
is($ignored->{error},'snapshot superseded','staleness visible in subscription history');
is($ignored->{snapshot},"snapshot:$ignored->{digest}",'snapshot link retained');
for (1..($ENV{SERVITOR_QUIET_POLLS} // 1)) {
    is(step(),'idle','unchanged process restart');
}
is(scalar receipts(),5,'polling creates no new receipts');
publish();
is(step(),'quiescence_offered','new independent publication');
select_watchers();
is(step(),'subscription_progress','retire subscriptions');
is(step(),'subscription_ignored','retired offer skipped') for 1..3;
is(step(),'idle','no remaining subscribers');
is(scalar rows(qw(workflow instance list)),4,'retirement starts no instances');
# A publication and a pending quiet start compete for the same step.
my $review = {
    version=>1,id=>'review',
    definition=>{initial=>'review',states=>[qw(review done)],terminal=>['done'],transitions=>[
        {name=>'accept',from=>'review',to=>'done',requires=>[]},
    ]},
    policy=>{states=>{review=>{decision=>{prompt=>'Review.',subject_ref=>'spec',choices=>[
        {id=>'accept',label=>'Accept',edge=>'accept'},
    ]}}}},
    subscriptions=>[{id=>'published',event=>'telos.spec.published',version=>1,inputs=>{spec=>'subject'}}],
};
put('.servitor/workflows/review.json',encode_json($review));
put('.servitor/workflows.json',encode_json({version=>1,workflows=>{
    review=>'.servitor/workflows/review.json',watch=>'.servitor/workflows/watch.json',
}}));
is(step(),'subscription_progress','enable both streams');
is(step(),'quiescence_offered','pending quiet offer');
publish();
is(step(),'subscription_started','ordinary publication starts first');
is(step(),'decision_requested','ordinary preparation wins');
is(step(),'subscription_ignored','new decision invalidates old snapshot');
is(step(),'quiescence_offered','unanswered decision permits quiescence');
system($sqlite,$controller,"INSERT INTO task_workspaces(project,task,config,owner)
    SELECT DISTINCT project,'task','{}','unknown' FROM workflow_subscriptions") == 0 or die;
is(step(),'idle','unresolved writer defers pending start');
system($sqlite,$controller,'DELETE FROM task_workspaces') == 0 or die;
is(step(),'subscription_started','released writer permits dispatch');
is(step(),'idle','waiting for operator does not cause a loop');
put('done.json',encode_json($artifact->{definition}));
one(qw(workflow definition publish --id independent --expected 0 --file done.json));
for my $name (qw(first second)) {
    put('trial',encode_json({operation_id=>$name,objective=>$name}));
    my $run=one(qw(authorization create --file trial))->{authorization_id};
    one(qw(workflow instance start --definition independent --revision 1 --id),$name,
        '--shadow-authorization-id',$run);
}
is(step(),'quiescence_offered','independent Runs contribute to the project snapshot');
my $observer=one('step');
is($observer->{event},'subscription_started','mixed snapshot starts observer');
ok(!exists one(qw(workflow instance show --id),$observer->{instance})->{shadow_authorization_id},
    'project-wide observation inherits neither Run');
done_testing();
