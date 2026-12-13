#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowResult ();
use ReflectionStrategy ();
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
my $cli = "$FindBin::Bin/../bin/servitor";
my $root=getcwd();
sub put { open my $f,'>:raw',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub call {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return wantarray ? @out : $out[0];
}
sub scenario {
    my ($mode)=@_;
    local $ENV{STRATEGY_TEST}=$mode;
    my $tmp = tempdir(CLEANUP=>1);
    chdir $tmp or die $!;
    local $ENV{XDG_STATE_HOME}="$tmp/state";
    local $ENV{PATH}="$tmp:$ENV{PATH}";
    system(qw(git init -q)) == 0 or die;
    put('at',"#!/bin/sh\n/bin/sh\nexit 0\n");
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
my $worker = $ENV{SERVITOR_WORKER};
$worker =~ s{.*/}{};
my ($outcome,$refs);
if (my $c=$request->{reflection}) {
    my ($id)=grep { $c->{facts}{$_}{fact}[0] eq 'recoverable' } keys %{$c->{facts}};
    my @proposals;
    if ($id) {
        my $round=$c->{facts}{$id}{fact}[4];
        my $op=$round ? ($ENV{STRATEGY_TEST} eq 'replan' ? 'replan' : 'improve') : 'repair';
        my $p={operation=>$op,key=>'recover',inputs=>[$id],benefit=>'Complete visit',change=>'Alternate attempt'};
        if ($op eq 'improve') { $p->{evaluation}='Compare classification cases' }
        else { $p->{failure}='Unavailable' }
        push @proposals,$p;
    }
    $id //= (sort keys %{$c->{facts}})[0];
    $outcome='assessed';
    $refs={assessment=>encode_json({version=>1,basis=>$request->{refs}{basis},dispositions=>[{
        objective=>$id,evidence=>[],assumptions=>[],uncertainty=>[],rationale=>'Read-only task',
        reconsider=>'New failure',proposals=>\@proposals}]})};
} elsif ($worker eq 'independent') {
    $outcome='done';
    $refs={report=>'independent'};
} elsif (exists $request->{refs}{cases}) {
    die "Leaked trial answers or production request" if keys(%{$request->{refs}})!=1 || $input =~ /secret-expected|production-data/;
    die "Different trial inputs" unless join(',',@{decode_json($request->{refs}{cases})}) eq 'A,B';
    $outcome='evaluated';
    $refs={answers=>encode_json($worker eq 'candidate' && $ENV{STRATEGY_TEST} ne 'tie' ? ['secret-expected','b'] : ['wrong','b'])};
} else {
    die "Missing revised approach" if $worker eq 'fallback' && !$request->{successor_plan}{change};
    die "Production request lost" unless $request->{refs}{spec};
    open my $log,'>>','attempts' or die $!;
    print {$log} "$worker\n";
    close $log;
    if ($worker eq 'original') {
        unless (-e 'retried') { open my $flag,'>','retried' or die $!; close $flag; exit 1 }
        exit 1 unless $ENV{STRATEGY_TEST} eq 'transient';
    }
    $outcome='done';
    $refs={report=>'accepted'};
}
open my $out,'>',$path or die $!;
print {$out} encode_json({result=>{$outcome=>{refs=>$refs,extra_refs=>[]}}});
close $out or die $!;
MOCK
    chmod 0700,'at','codex';
    mkdir '.servitor';
    mkdir '.servitor/providers';
    for my $provider (qw(reflection original fallback candidate independent)) {
        symlink "$FindBin::Bin/../providers/codex",".servitor/providers/$provider" or die $!;
    }

    my $task={version=>1,id=>'sample',subscriptions=>[{id=>'publish',event=>'telos.spec.published',version=>1,inputs=>{spec=>'subject'}}],
        definition=>{initial=>'check',states=>[qw(check done)],terminal=>['done'],transitions=>[
            {name=>'accept',from=>'check',to=>'done',requires=>['report']}]},
        policy=>{states=>{check=>{provider=>'original',prompt=>'production-data',outcomes=>{done=>'accept'},
            recovery=>{read_only=>JSON::PP::true,reflect=>JSON::PP::true}}}}};
    put('.servitor/sample.json',encode_json($task));
    open my $file,'<',"$FindBin::Bin/../workflows/reflection.json" or die $!;
    my $audit=decode_json(do { local $/; <$file> });
    my $cases=[{input=>'A',expected=>'secret-expected'},{input=>'B',expected=>'b'}];
    $audit->{policy}{states}{assessing}{followups}={repair=>JSON::PP::true,replan=>'fallback',
        improve=>{candidate=>'candidate',cases=>$cases}};
    put('.servitor/audit.json',encode_json($audit));
    my $workflows={audit=>'.servitor/audit.json',task=>'.servitor/sample.json'};
    my $parallel=$mode eq 'transient' || $mode eq 'replan';
    if ($parallel) {
        my $other=decode_json(encode_json($task));
        $other->{id}='independent';
        $other->{policy}{states}{check}{provider}='independent';
        $other->{policy}{states}{check}{recovery}={read_only=>JSON::PP::true};
        $workflows->{independent}='.servitor/independent.json';
        put($workflows->{independent},encode_json($other));
    }
    put('.servitor/workflows.json',encode_json({version=>1,workflows=>$workflows}));
    call('step');
    put('spec','Classify');
    call(qw(telos spec publish --title Test --body-file spec));
    my ($last,$waits,$withdraw);
    for (1..150) {
        $last=call('step');
        die encode_json($last) if $last->{blocker} || ($last->{event}//'') eq 'blocked';
        last if ($last->{status}//'') eq 'idle';
        if ($parallel && ($last->{event}//'') eq 'reflection_retry') {
            my ($other)=grep { $_->{definition}=~/^independent-/ } call(qw(workflow instance list));
            is($other->{state},'done','independent subscriber finished before repair');
            $parallel=0;
        }
        if ($mode eq 'revoked') {
            $withdraw=1 if ($last->{event}//'') eq 'reflection_retry';
            if ($withdraw && ($last->{event}//'') eq 'claim_receipt') {
                $task->{policy}{states}{check}{recovery}{reflect}=JSON::PP::false;
                put('.servitor/sample.json',encode_json($task));
            }
            if (($last->{event}//'') eq 'strategy_withdrawn') {
                is($last->{detail},'source policy changed','live permission checked before launch');
                open my $log,'<','attempts' or die $!;
                is(scalar(()=<$log>),1,'withdrawn retry never ran');
                my $receipt=call(qw(project followups));
                is($receipt->{state},'obsolete','receipt shows withdrawal');
                chdir $root or die $!;
                return;
            }
        }
        if ($mode eq 'tie') {
            $waits=($last->{status}//'') eq 'waiting' ? ($waits//0)+1 : 0;
            last if $waits>3;
        }
    }
    ok(!$parallel,'observed repair after independent work');
    my $rest=$mode eq 'tie' ? 'waiting' : 'idle';
    is($last->{status},$rest,'controller settled') or diag encode_json([call(qw(project followups))]);
    my @rows=call(qw(project followups));
    my $next=$mode eq 'replan' ? 'fallback' : 'candidate';
    is($rows[0]{reason},'retry','one repair');
    my ($original)=grep { $_->{definition}=~/^sample-/ } call(qw(workflow instance list));
    is($rows[0]{target_instance},$original->{id},'retry identifies original workflow');
    is($original->{state},$mode eq 'tie' ? 'check' : 'done','only accepted results advance');
    my $action=call(qw(action list --instance),$original->{id});
    is(scalar @{$action->{data}{previous_attempts}},$mode =~ /^(transient|tie)$/ ? 1 : 2,'prior attempts retained');
    is($action->{data}{result}{refs}{report},'accepted','original required report') unless $mode eq 'tie';
    open my $log,'<','attempts' or die $!;
    chomp(my @attempts=<$log>);
    is_deeply(\@attempts,['original','original',($mode =~ /^(transient|tie)$/ ? () : $next)],'bounded attempts');
    if ($mode eq 'improve') {
        like($rows[1]{reason},qr/^selected/,'candidate selected after strict improvement');
    }
    like($rows[1]{reason},qr/^retained/,'tie preserves original strategy') if $mode eq 'tie';
    is(call('step')->{status},$rest,'unchanged snapshot does not loop');
    chdir $root or die $!;
}
for my $mode (qw(transient replan improve tie revoked)) {
    subtest $mode => sub { scenario($mode) };
}
my $fixtures=[{input=>'a',expected=>'A'},{input=>'b',expected=>'B'}];
for my $invalid ('not-json','["A"]','["A",2]','["A","B","C"]') {
    ok(!defined ReflectionStrategy::score($fixtures,$invalid),'malformed answers cannot win');
}
for my $grant (
    {repair=>1},
    {replan=>'unsafe path'},
    {improve=>{candidate=>'next',cases=>[]}},
    {improve=>{candidate=>'next',cases=>[$fixtures->[0],$fixtures->[0]]}},
    {improve=>{candidate=>'next',cases=>$fixtures},replan=>'next'}
) {
    eval { ReflectionStrategy::validate($grant) };
    ok($@,'invalid or conflicting strategy policy rejected');
}
done_testing();
