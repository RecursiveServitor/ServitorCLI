#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Encode ();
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
sub reject { return system($cli,@_) != 0 }

sub instance { one(qw(workflow instance show --id),$_[0]) }
sub history { [rows(qw(workflow transition history --id),$_[0])] }
sub write_json { put($_[0],encode_json($_[1])) }
sub decision {
    my ($id,$choice,$text) = @_;
    my $step = one('step');
    is($step->{event},'decision_requested',"$id requests a decision") or diag explain $step;
    my $request = one(qw(workflow decision list --open --id),$id);
    write_json('reply',{operation_id=>"reply-$id",expected=>0,subject=>$request->{request}{subject},
        choice=>$choice,defined($text) ? (text=>$text) : ()});
    one(qw(workflow decision respond --id),$request->{id},qw(--file reply));
    return $request->{request};
}
sub send_result {
    my $prepared = one('step');
    is($prepared->{state},'prepared','controller pins the successor before sending') or diag explain $prepared;
    my $step = one('step');
    is($step->{event},'successor_started','handoff applied') or diag explain $step;
    return instance($step->{detail});
}

# The selections, artifact ids, states and result names are all project-owned.
my $a = {version=>1,id=>'indigo',definition=>{
    initial=>'mix',states=>[qw(mix pour sealed)],terminal=>['sealed'],transitions=>[
        {name=>'ready',from=>'mix',to=>'pour',requires=>['sample']},
        {name=>'again',from=>'pour',to=>'mix',requires=>[]},
        {name=>'sent',from=>'pour',to=>'sealed',requires=>['successor']},
    ]},policy=>{states=>{
        mix=>{decision=>{subject_ref=>'brief',prompt=>'Choose a colour.',choices=>[
            {id=>'submit',label=>'Submit',edge=>'ready',text=>'required',text_ref=>'sample'}]}},
        pour=>{handoff=>{selection=>'station.two',transition=>'sent',
            inputs=>{brief=>'initial.brief',swatch=>'result.sample'},optional_inputs=>{extra=>'result.note'}}},
    }}};
my $b = {version=>1,id=>'prism',definition=>{
    initial=>'look',states=>[qw(look adjust finished)],terminal=>['finished'],transitions=>[
        {name=>'revise',from=>'look',to=>'adjust',requires=>['note']},
        {name=>'keep',from=>'look',to=>'finished',requires=>[]},
        {name=>'returned',from=>'adjust',to=>'finished',requires=>[]},
    ]},policy=>{states=>{
        look=>{decision=>{subject_ref=>'swatch',prompt=>'Examine the swatch.',choices=>[
            {id=>'fix',label=>'Adjust',edge=>'revise',text=>'required',text_ref=>'note'},
            {id=>'keep',label=>'Keep',edge=>'keep'}]}},
        adjust=>{handoff=>{selection=>'station.one',transition=>'returned',
            inputs=>{brief=>'initial.brief',previous=>'initial.swatch',feedback=>'result.note'}}},
    }}};
my ($first,$second) = qw(.servitor/workflows/x.json .servitor/workflows/y.json);
write_json($first,$a);
write_json($second,$b);
write_json('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'station.one'},
    workflows=>{'station.one'=>$first,'station.two'=>$second}});
ok(one(qw(workflow check station.one))->{ok},'workflow check recognizes a handoff without an executor');
ok(one(qw(workflow check station.two))->{ok},'a reverse selection does not recurse');
for my $invalid ({selection=>'unknown'},{transition=>'again'},{inputs=>{x=>'visit.sample'}}) {
    my $copy = decode_json(encode_json($a));
    my $stage = $copy->{policy}{states}{pour};
    $stage->{handoff} = {%{$stage->{handoff}},%$invalid};
    write_json($first,$copy);
    ok(reject(qw(workflow check station.one)),'check rejects invalid selection, edge or input');
}
{
    my $copy = decode_json(encode_json($a));
    my $handoff = $copy->{policy}{states}{pour}{handoff} = {
        transition=>'sent',targets=>[
            {selection=>'station.two',inputs=>{swatch=>'result.sample'}},
            {selection=>'station.one',inputs=>{brief=>'initial.brief'}}]};
    write_json($first,$copy);
    ok(reject(qw(workflow check station.one)),'multiple targets cannot promise a single successor');
    $copy->{definition}{transitions}[2]{requires} = ['successors'];
    write_json($first,$copy);
    ok(one(qw(workflow check station.one))->{ok},'parallel handoff with independent bindings');
    $copy->{decision_entries} = {confirm=>'mix'};
    $handoff->{targets}[1]{decision_entry} = 'confirm';
    write_json($first,$copy);
    ok(one(qw(workflow check station.one))->{ok},'decision entry binds the subject');
    for my $state ('pour','sealed','missing') {
        local $copy->{decision_entries}{confirm} = $state;
        write_json($first,$copy);
        ok(reject(qw(workflow check station.one)),'entry must refer to an operator decision');
    }
    for my $bad ({selection=>'unknown'},{selection=>'station.two'},
                 {decision_entry=>'unknown'},{inputs=>{},optional_inputs=>{brief=>'initial.brief'}},
                 {inputs=>{authorization_id=>'initial.brief'}},{transition=>'again'}) {
        local $handoff->{targets}[1] = {%{$handoff->{targets}[1]},%$bad};
        write_json($first,$copy);
        ok(reject(qw(workflow check station.one)),'check validates every parallel target');
    }
}
write_json($first,$a);
write_json('.servitor/resources.json',{version=>1,providers=>{alpha=>'plan'},resources=>{plan=>{}}});
write_json('.servitor/run-defaults.json',{version=>1,grants=>{plan=>{access=>'subscription'}}});
write_json('brief',{id=>'origin',title=>'Paint',brief=>'Match the sky.'});
my $run = one(qw(project brief --file brief))->{authorization_id};
ok($run,'project supplies a measured Run');
my $sample = "Blue \x{2603}\n";
one(qw(workflow transition apply --id origin --expected 0 --operation-id original --name ready
    --ref authorization_id=forged --ref selection=station.one --ref run_overrides=forged --ref), "sample=" . Encode::encode_utf8($sample));
my $incoming = history('origin')->[0];
my $db = "$dir/state/servitor/workflow.sqlite3";
is(system('sqlite3',$db,'DROP TABLE workflow_successors; PRAGMA user_version=9;'),0,'simulate the previous schema');
is_deeply(history('origin'),[$incoming],'upgrade preserves existing results');
my $step = one('step');
is($step->{state},'prepared','handoff prepared') or diag explain $step;
one('pause');
one('step');
is(scalar rows(qw(workflow instance list)),1,'paused controller does not start a successor');
one('resume');
my $action = one(qw(action show),$step->{action});
my $data = $action->{data};
is($data->{authorization_id},$run,'prepared action retains authority');
my @start = (qw(workflow successor start --id origin --expected 1 --operation-id),$action->{id},
    '--definition',$data->{successor_policy}{definition},'--policy-digest',$data->{successor_digest},'--file','bindings');
my $h = $data->{handoff};
for my $bad ({transition=>'again'},{inputs=>{x=>'result.missing'}},{inputs=>{authorization_id=>'result.authorization_id'}},
             {transition=>'absent'},{run_overrides=>{}},{optional_inputs=>{brief=>'result.sample'}}) {
    write_json('bindings',{%$h,%$bad});
    ok(reject(@start),'invalid or incomplete handoff rejected');
}
is(scalar rows(qw(workflow instance list)),1,'failed transitions leave no orphan');
is_deeply(history('origin'),[$incoming],'failed starts leave the result untouched');

# Interrupt after the workflow transaction, before recording the controller receipt.
write_json('bindings',$h);
my $sent = one(@start);
my $target = $sent->{refs}{successor};
is_deeply(one(@start),$sent,'exact replay returns the same transition');
write_json('bindings',{%$h,selection=>'station.one'});
ok(reject(@start),'cannot redirect a committed handoff');
write_json('bindings',$h);
ok(reject(@start,'--operation-id','competing'),'another operation cannot send the same visit');
my $before_upgrade = instance($target);
# Recreate the v10 single-successor key with a real unacknowledged start.
is(system('sqlite3',$db,qq{ALTER TABLE workflow_successors RENAME TO saved;},
    ".read $FindBin::Bin/../lib/workflow.sql",
    'INSERT INTO workflow_successors SELECT * FROM saved; DROP TABLE saved;'),0,'restore v10 handoff');
my $child = instance($target);
is_deeply($child,$before_upgrade,'migration preserves the existing successor and its policy binding');
is_deeply($child->{refs},{brief=>'Match the sky.',swatch=>$sample},'only named inputs cross the boundary');
is($child->{authorization_id},$run,'result cannot supply authority');
is_deeply([@{$child->{predecessor}}{qw(instance sequence operation_id selection)}],
    ['origin',1,'original','station.two'],'backlink identifies immutable source result and selection');
is($child->{predecessor}{policy_digest},$data->{successor_digest},'policy digest preserved');
is($sent->{refs}{selection},'station.two','result cannot choose destination');
is_deeply(one(qw(executor trace),$target)->{instance}{predecessor},$child->{predecessor},'executor can trace the source');
ok(instance('origin')->{terminal},'source closes with the successor start');
$b->{policy}{states}{look}{decision}{prompt}='Changed after preparation.';
write_json($second,$b);
is(one('step')->{event},'successor_started','controller recovers committed transition');
is(scalar rows(qw(workflow instance list)),2,'reconciliation does not duplicate successor');
is(one(qw(action show),$action->{id})->{state},'applied','controller records source receipt');
my $question = decision($target,'fix','More violet.');
is($question->{prompt},'Examine the swatch.','pinned policy survives project edits');
is($question->{subject},$sample,'decision reviews the exact result');
my $revision = send_result();
isnt($revision->{id},'origin','feedback opens a fresh visit');
is_deeply($revision->{refs},{brief=>'Match the sky.',previous=>$sample,feedback=>'More violet.'},'feedback and earlier result delivered together');
is($revision->{authorization_id},$run,'correction inherits original Run');
is($revision->{predecessor}{instance},$target,'correction points to review');
decision($revision->{id},'submit','Violet.');
my $last = send_result();
is($last->{refs}{swatch},'Violet.','corrected result can proceed');
is($last->{authorization_id},$run,'same Run reaches final review');
is($last->{predecessor}{instance},$revision->{id},'final review points to revision');
decision($last->{id},'keep');
ok(instance($last->{id})->{terminal},'final review completed');
is_deeply(history('origin'),[$incoming,$sent],'original history intact through correction');
is_deeply(one(@start),$sent,'late replay preserves advanced successor');
is(scalar rows(qw(workflow instance list)),4,'one instance per visit in the chain');
is(one('step')->{status},'idle','no outstanding work');

# Stop at preparation, edit the destination and restart before the workflow write.
unlink '.servitor/run-defaults.json' or die $!;
write_json('trial',{operation_id=>'trial',objective=>'Check attribution'});
my $shadow = one(qw(authorization create --file trial))->{authorization_id};
write_json('brief',{id=>'repeat',title=>'Repeat',brief=>'Match the sky.',shadow_authorization_id=>$shadow});
one(qw(project brief --file brief));
one(qw(workflow transition apply --id repeat --expected 0 --operation-id prior --name ready
    --ref sample=old --ref note=stale));
one(qw(workflow transition apply --id repeat --expected 1 --operation-id rewind --name again));
one(qw(workflow transition apply --id repeat --expected 2 --operation-id newer --name ready --ref sample=new));
is(one('step')->{state},'prepared','new visit prepared before restart');
$b->{policy}{states}{look}{decision}{prompt}='Changed a second time.';
write_json($second,$b);
my $resumed = one('step');
is($resumed->{event},'successor_started','prepared handoff resumes after restart');
my $repeat = instance($resumed->{detail});
is($repeat->{shadow_authorization_id},$shadow,'shadow authority also follows the source');
is_deeply($repeat->{refs},{swatch=>'new',brief=>'Match the sky.'},'optional ref never falls back to stale result');
is($repeat->{predecessor}{sequence},3,'link identifies the correct visit');
is(decision($repeat->{id},'keep')->{prompt},'Changed after preparation.','pin survives edits before workflow commit');

write_json('brief',{id=>'supersede',title=>'Compete',brief=>'A different request.'});
one(qw(project brief --file brief));
one(qw(workflow transition apply --id supersede --expected 0 --operation-id other --name ready --ref sample=red));
my $stale = one('step');
is($stale->{state},'prepared','competing visit prepared');
one(qw(workflow transition apply --id supersede --expected 1 --operation-id instead --name again));
one('step');
is(one(qw(action show),$stale->{action})->{state},'superseded','competing transition retires pending handoff');
is(scalar rows(qw(workflow instance list)),7,'no successor for a superseded visit');
done_testing;
