#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowResult ();
use ReflectionFollowup ();
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME}="$tmp/state";
local $ENV{PATH}="$tmp:$ENV{PATH}";
system(qw(git init -q)) == 0 or die;
sub put { open my $f,'>:raw',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub call {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return wantarray ? @out : $out[0];
}
put('at',"#!/bin/sh\nexec /bin/sh\n");
put('codex',<<'MOCK');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
local $/;
my $input=<STDIN>;
my ($line)=$input =~ /^(\{"contracts".*\})$/m;
my $request=decode_json($line);
my ($path)=map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
die "missing read-only flag" unless grep { $_ eq 'read-only' } @ARGV;
if (my $query = $request->{refs}{inquiry}) {
    my $q=decode_json($query);
    die "missing scope" unless $q->{proposal}{gap} eq 'No output evidence';
    open my $log,'>>','checks' or die $!;
    print {$log} "check\n";
    close $log;
    open my $out,'>',$path or die $!;
    print {$out} encode_json({result=>{observed=>{refs=>{source=>'usage.txt',verdict=>'pass',report=>'Usage lists all outputs'},extra_refs=>[]}}});
    close $out;
    exit;
}
my $c = $request->{reflection};
my ($id) = grep { ($c->{facts}{$_}{content}{body}//'') eq 'Provide usage.' } keys %{$c->{facts}};
die "missing spec" unless $id;
die "missing Work" unless grep { ($_->{content}{criteria}//'') eq 'Provide usage.' } values %{$c->{facts}};
my $p = {key=>'check-usage',operation=>'investigate',inputs=>[$id],benefit=>'Verify usage',gap=>'No output evidence',observation=>'Capture usage'};
my $ask={operation=>'ask',key=>'priority',inputs=>[$id],benefit=>'Choose output mode',
    conflict=>'Short or detailed output?',precedence=>'Explicit priorities conflict',
    options=>[{choice=>'Short',consequence=>'Less detail'},{choice=>'Long',consequence=>'More reading'}]};
my $d = {objective=>$id,evidence=>[],rationale=>'Usage is unverified.',assumptions=>['CLI only'],
    uncertainty=>['Output format'],reconsider=>'New output',proposals=>[$ask,$p]};
my $a = {version=>1,basis=>$request->{refs}{basis},dispositions=>[$d]};
open my $f,'>',$path or die $!;
print {$f} encode_json({result=>{assessed=>{refs=>{assessment=>encode_json($a)},extra_refs=>[]}}});
close $f or die;
MOCK
chmod 0700,'at','codex';
mkdir '.servitor';
mkdir '.servitor/providers';
symlink "$FindBin::Bin/../providers/codex",'.servitor/providers/reflection' or die $!;
sub select_policy {
    put('.servitor/workflows.json',encode_json({version=>1,workflows=>{audit=>shift}}));
}
sub settle {
    for (1..95) {
        my $r=call('step');
        die encode_json($r) if $r->{blocker} || ($r->{state}//'') eq 'failed' || ($r->{event}//'') eq 'blocked';
        return if ($r->{status}//'') eq 'idle';
    }
    die "Never settled";
}
symlink "$FindBin::Bin/../providers/codex",'.servitor/providers/checker' or die $!;
open my $file,'<',"$FindBin::Bin/../workflows/reflection.json" or die $!;
my $copy=decode_json(do { local $/; <$file> });
$copy->{id}='audit-copy';
$copy->{policy}{states}{assessing}{followups}={ask=>JSON::PP::true,investigate=>'checker'};
put('.servitor/copy.json',encode_json($copy));
select_policy('.servitor/copy.json');
ok(call(qw(workflow check audit))->{ok},'workflow check resolves both providers');
my $scope={facts=>{a=>{fact=>[qw(obligation s 1 usage)]},
    b=>{fact=>[qw(delivery s 1 main abc delivered)]},c=>{fact=>[qw(delivery other 1 release xyz delivered)]}},
    targets=>{main=>'abc',release=>'xyz'}};
is_deeply(ReflectionFollowup::targets($scope,'a'),{main=>'abc'},'unrelated commit cannot satisfy this obligation');
put('spec','Provide usage.');
my $spec=call(qw(telos spec publish --title Usage --body-file spec));
call(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file spec --criteria-file spec));
sub followups { call(qw(project followups)) }
sub until_event {
    my ($event)=@_;
    for (1..60) {
        my $r=call('step');
        return $r if ($r->{event}//'') eq $event;
        die encode_json($r) if $r->{blocker} || ($r->{status}//'') eq 'idle' || ($r->{event}//'') eq 'blocked';
    }
    die "Did not reach $event";
}
until_event('transition_receipt');
my @ops=followups();
is_deeply([map { $_->{state} } @ops],[qw(pending pending)],'operations committed with assessment');
my $db="$tmp/state/servitor/servitor.sqlite3";
sub sql { system('sqlite3',$db,shift)==0 or die }
sql("CREATE TRIGGER cut BEFORE UPDATE ON reflection_followups WHEN NEW.state='started'
    BEGIN SELECT RAISE(ABORT,'cut after Workflow commit'); END;");
is(call('step')->{event},'followup_blocked','interrupted start');
sql('DROP TRIGGER cut;');
is(until_event('followup_started')->{operation},'ask','question gets independent visit');
is(call('step')->{event},'decision_requested','tradeoff surfaced');
settle();
my @questions=call(qw(workflow decision list --open));
is(scalar @questions,1,'one unresolved question across repeated assessments');
my $question=$questions[0];
is_deeply([map { $_->{label} } @{$question->{request}{choices}}],
    ['Short - Less detail','Long - More reading'],'operator sees the cost of each alternative');
is($question->{request}{preview},'Explicit priorities conflict','request explains unresolved precedence');
is($question->{request}{subject},$ops[0]{subject},'question scoped to objective');
@ops=followups();
is_deeply([map { $_->{state} } @ops],[qw(started started reused reused)],'new evidence wakes evaluator once and deduplicates both responses');
my @history=call(qw(project reflections));
my $snapshot=call(qw(project snapshot --ref),$history[0]{snapshot});
my ($fact)=grep { $_->[0] eq 'observation' } @{$snapshot->{facts}};
is($fact->[4],'Usage lists all outputs','independent check contributes observation');
is($fact->[6],'pass','verdict preserved separately from prose');
my $instance={refs=>{inquiry=>encode_json({targets=>{branch=>'abc'}})}};
for my $case (['pass','other'],['maybe','abc']) {
    eval { Reflection::check_observation($instance,{verdict=>$case->[0],source=>$case->[1],report=>'ok'}) };
    ok($@,'wrong commit or unsupported verdict refused');
}
ok(eval { Reflection::check_observation($instance,{verdict=>'inconclusive',source=>'abc',report=>'Unavailable'}); 1 },
    'inconclusive evidence stays explicit');
put('answer',encode_json({expected=>0,subject=>$ops[0]{subject},choice=>'option2',operation_id=>'reply'}));
my @respond=(qw(workflow decision respond --id),$question->{id},qw(--file answer));
my $response=call(@respond);
is_deeply(scalar call(@respond),$response,'answer replay');
settle();
@history=call(qw(project reflections));
is(scalar @history,3,'answer wakes assessment once');
$snapshot=call(qw(project snapshot --ref),$history[0]{snapshot});
my ($answer)=grep { $_->[0] eq 'alignment' } @{$snapshot->{facts}};
like($answer->[3],qr/option2/,'answer survives restart');
@questions=call(qw(workflow decision list --open));
is(scalar @questions,0,'same conflict cannot reopen');
open my $checks,'<','checks' or die $!;
my @checks=<$checks>;
is(scalar @checks,1,'check ran once while question open');
# A different strategy is authorized, then revoked after the queue claim.
symlink "$FindBin::Bin/../providers/codex",'.servitor/providers/alternative' or die $!;
$copy->{policy}{states}{assessing}{followups}={investigate=>'alternative'};
put('.servitor/copy.json',encode_json($copy));
until_event('followup_started');
until_event('claim_receipt');
select_policy('builtin:reflection');
is(call('step')->{event},'followup_withdrawn','withdrawal wins before provider launch');
@ops=followups();
is($ops[-1]{state},'obsolete','withdrawal durable');
is($ops[-1]{reason},'authority withdrawn','withdrawal reason visible');
settle();
open my $again,'<','checks' or die $!;
is(scalar(()=<$again>),1,'withdrawn provider never started');
@questions=call(qw(workflow decision list --open));
is(scalar @questions,0,'losing investigation authority never requests an operator preference');
done_testing();
