#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin";
use JSON::PP;
use Test::More;
use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $repair = $ENV{SERVITOR_REPAIR_TEST};
my $missed = $ENV{SERVITOR_MISSED_INTENT};
my $verification = $ENV{SERVITOR_VERIFY_DECISIONS};
my $diagnosis = $ENV{SERVITOR_DIAGNOSIS};
my $revise = ($diagnosis//'') eq 'revise';
my $renamed = $ENV{SERVITOR_RENAMED_DELIVERY};
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{INTENT_TEST} = $dir;
mkdir "$dir/repo" or die $!;
chdir "$dir/repo" or die $!;

sub put { open my $f,'>:raw',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub run {
    open my $f,'-|',@_ or die $!;
    my @out = <$f>;
    close $f or die "@_ failed\n";
    return @out;
}
sub rows { map { decode_json($_) } run($cli,@_) }
sub one { my ($r)=rows(@_); $r }
sub git { chomp(my @out=run('git',@_)); join "\n", @out }
sub reject { system($cli,@_) != 0 }
sub interview { one(qw(telos interview show --id intent)) }
sub until_step {
    my ($check) = @_;
    # Disputes and repairs may run several complete test/review cycles.
    # Bound a stalled step sequence separately from the whole scenario.
    my $start = time;
    my ($progress,$last) = ($start,{});
    while (time - $start < 240 && time - $progress < 45) {
        my $receipt = one('step');
        die $receipt->{blocker} if $receipt->{blocker};
        die $receipt->{detail} if ($receipt->{event} // '') eq 'blocked';
        if (defined $receipt->{event}) {
            $last = $receipt;
            $progress = time;
        }
        my $found = $check->($receipt);
        return $found if $found;
        sleep .03 if $receipt->{status};
    }
    die "Controller did not reach expected state " . encode_json({
        elapsed=>int(time-$start),stalled=>int(time-$progress),last_event=>$last,
        instances=>[map { +{id=>$_->{id},state=>$_->{state},sequence=>$_->{sequence}} }
            rows(qw(workflow instance list))]}) . "\n";
}

git(qw(init -q));
git(qw(config user.name Fixture));
git(qw(config user.email fixture@example.test));
if ($diagnosis) { put('alpha.txt',"alpha\n"); git(qw(add alpha.txt)) }
git(qw(commit -qm base --allow-empty));
git(qw(branch delivery));
git(qw(branch other));
my $base = git(qw(rev-parse HEAD));
put("$dir/brief",$diagnosis ? "Provide both concise output and detailed diagnostics.\n" : "Give the command useful output.\n");
put("$dir/answer","Produce alpha, beta, and something that consumes alpha.\n");
put("$dir/changes",$revise || ($diagnosis//'') eq 'infer' ? "Prefer concise output when the two conflict.\n" : $missed ? "Also include usage.txt documenting the outputs.\n" : "Make that criterion explicit about the combined result.\n");
put("$dir/at",<<'AT');
#!/bin/sh
set -eu
file=$(mktemp "$INTENT_TEST/at.XXXXXXXX")
cat > "$file"
(sh "$file"; rm -f "$file") </dev/null >>"$INTENT_TEST/scheduled.log" 2>&1 &
echo "job $$ at now" >&2
AT
put("$dir/codex",<<'MOCK');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use Time::HiRes qw(sleep);
local $/;
my $input=<STDIN>;
my ($line)=$input =~ /^({"contracts".*})$/m;
my $req=decode_json($line);
my ($path)=map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
my ($visit,$refs,$work)=@$req{qw(visit refs work)};
my %adapter = (repairing=>'implementer',diagnosing=>'validator',assessing=>'prioritizer',planning=>'prioritizer',implementing=>'implementer',
    testing=>'validator',reviewing=>($ENV{SERVITOR_RENAMED_DELIVERY} ? 'copied-reviewer' : 'reviewer'));
$adapter{$visit}='reflection' if $req->{reflection};
$adapter{$visit}='validator' if $refs->{inquiry};
die "Wrong adapter for $visit: $ENV{SERVITOR_WORKER}" unless $ENV{SERVITOR_WORKER} =~ m{/\Q$adapter{$visit}\E\z};
my ($outcome,$result)=('ok',{});
if (my $context=$req->{reflection}) {
    my $facts=$context->{facts};
    my ($usage)=grep { $facts->{$_}{fact}[0] eq 'obligation' && $facts->{$_}{fact}[3] eq 'usage' } keys %$facts;
    my ($seen)=grep { $facts->{$_}{fact}[0] eq 'observation' } keys %$facts;
    my @inputs;
    if ($ENV{SERVITOR_MISSED_INTENT}) {
        ($usage)=grep { $facts->{$_}{fact}[0] eq 'delivery' } keys %$facts;
        my $intent=$facts->{$usage}{content}{intent};
        die "Missing interview" unless $intent->{interview} eq 'intent' && $intent->{approval} eq 'approved';
        my ($change)=grep { $facts->{$_}{content}{kind} eq 'changes' } @{$intent->{turns}};
        die "Missing correction" unless $change && $facts->{$change}{content}{text} =~ /include usage\.txt/;
        @inputs=($change);
    } else {
        die "Missing obligation" unless $usage && $facts->{$usage}{content}{criterion} =~ /usage message/;
    }
    my $p=$seen ? {operation=>'repair',failure=>'Missing usage',change=>'Document outputs'}
                : {operation=>'investigate',gap=>'Usage unverified',observation=>'Check usage.txt'};
    @$p{qw(inputs key benefit)}=([$usage,@inputs],'usage','Document outputs');
    $outcome='assessed';
    $result->{assessment}=encode_json({version=>1,basis=>$refs->{basis},dispositions=>[{
        objective=>$usage,evidence=>[($seen ? ($seen) : ()),@inputs],
        rationale=>$seen ? 'The delivery lacks usage.txt' : 'Usage requires evidence',
        assumptions=>[],uncertainty=>$seen ? [] : ['Usage may be absent'],reconsider=>'New delivery',proposals=>[$p]}]});
} elsif ($refs->{inquiry}) {
    my $tip=decode_json($refs->{inquiry})->{targets}{'refs/heads/delivery'};
    die "Missing target" unless $tip =~ /^[a-f0-9]{40}$/;
    system('git','cat-file','-e',"$tip:alpha.txt")==0 or die "Wrong tree";
    system('git','cat-file','-e',"$tip:usage.txt")!=0 or die "Unexpected usage";
    $outcome='observed';
    $result={source=>$tip,verdict=>'fail',report=>'Missing usage.txt'};
} elsif ($visit eq 'assessing') {
    die "Interview conflates criteria with publication" unless $input =~ /Leave target advancement and delivery receipts to the controller/;
    if (!$req->{sequence}) {
        $outcome='ask';
        $result->{questions}='What outputs should the command produce?';
    } else {
        $outcome='propose';
        $result->{draft}="Produce the agreed command outputs.\n";
        $result->{obligations}=encode_json({version=>1,obligations=>[{
            id=>'outputs',scope=>'repository',
            criterion=>$refs->{changes} ? 'The combined result contains alpha, beta, and a consumer of alpha.'
                : 'The result contains alpha, beta, and a consumer of alpha.',
        },($ENV{SERVITOR_MISSED_INTENT} ? () : ({id=>'usage',scope=>'repository',criterion=>'The usage message documents the outputs.'}))]});
    }
} elsif ($visit eq 'planning') {
    die "Planner lacks the prepublication boundary" unless $input =~ /criteria so they can be checked against a candidate before publication/;
    my $gaps=decode_json($refs->{gaps});
    die "Approved gap missing" unless @$gaps == ($ENV{SERVITOR_MISSED_INTENT} ? 1 : 2) && $gaps->[0]{obligation} eq 'outputs'
        && $gaps->[0]{criterion} =~ /combined result/;
    $result->{plan}=encode_json({version=>1,dispositions=>[],items=>[map {
        {id=>$_,mode=>($ENV{SERVITOR_VERIFY_DECISIONS} && $_ eq 'alpha' ? 'verify' : 'implement'),instructions=>$_,criteria=>"Verify $_",priority=>1,
         obligations=>$ENV{SERVITOR_MISSED_INTENT} ? ['outputs'] : ['outputs','usage'],requires=>($_ eq 'gamma' ? ['alpha'] : []),resources=>[]}
    } qw(alpha beta gamma)]});
} elsif ($visit eq 'implementing') {
    my $kind=$work->{instructions};
    my $dir=$ENV{INTENT_TEST};
    open my $marker,'>',"$dir/started-$kind" or die $!;
    close $marker or die $!;
    if ($ENV{SERVITOR_VERIFY_DECISIONS} && $kind eq 'alpha') {
        die "No prior findings" unless ($refs->{findings}//'') eq 'Missing alpha';
    } elsif (!$ENV{SERVITOR_VERIFY_DECISIONS} && ($kind eq 'alpha' || $kind eq 'beta')) {
        my $other=$kind eq 'alpha' ? 'beta' : 'alpha';
        for (1..200) { last if -f "$dir/started-$other"; sleep .05 }
        die "Independent work did not overlap" unless -f "$dir/started-$other";
    }
    die "Dependent work lacks alpha" if $kind eq 'gamma' && !-f 'alpha.txt';
    open my $file,'>',"$kind.txt" or die $!;
    print {$file} "$kind\n";
    close $file or die $!;
    if ($ENV{SERVITOR_REPAIR_TEST} && $kind eq 'gamma') {
        open my $consumer,'>','consumer.pl' or die $!;
        print {$consumer} 'print -f "beta.txt" ? "wrong" : "alpha";';
        close $consumer or die $!;
    }
} elsif ($visit eq 'repairing') {
    die "Missing repair lineage" unless $refs->{failed_candidate} eq $refs->{candidate}
        && decode_json($refs->{counterexamples})->[0]{actual} eq 'wrong'
        && $work->{instructions} =~ /Repair the combined candidate/;
    die "Bad repair base" unless -f 'beta.txt' && -f 'consumer.pl';
    open my $consumer,'>','consumer.pl' or die $!;
    print {$consumer} $ENV{SERVITOR_REPAIR_TEST} eq 'repeat' ? 'print "still wrong";' : 'print "alpha";';
    close $consumer or die $!;
} elsif ($visit eq 'diagnosing') {
    die "Diagnosis must be read only" unless grep { $_ eq 'read-only' } @ARGV;
    my $intent=$req->{verification}{intent};
    die "Missing interview" unless $intent->{interview} eq 'intent';
    if (($ENV{SERVITOR_DIAGNOSIS}//'') =~ /^(tradeoff|infer)$/) {
        open my $snapshot,'>',"$ENV{INTENT_TEST}/diagnosis.json" or die $!;
        print {$snapshot} encode_json({inputs=>{intent=>$intent,candidate=>$refs->{candidate},
            report=>$refs->{report},summary=>'alpha',detail=>'alpha: detailed diagnostics'},
            grants=>{mode=>'read-only'}});
        close $snapshot or die $!;
    }
    $result->{candidate}=$refs->{candidate};
    if (!$ENV{SERVITOR_DIAGNOSIS}) {
        $outcome='permission';
        $result->{operation}='Authorize implementation of the missing alpha output?';
        $result->{basis}=$refs->{findings} // $refs->{report};
    } elsif ($ENV{SERVITOR_DIAGNOSIS} eq 'limit') {
        $outcome='limit';
        $result->{reason}='No grant to read the test service. Supply an offline fixture.';
    } elsif ($ENV{SERVITOR_DIAGNOSIS} eq 'revise' && $refs->{report} eq 'Read failed') {
        $outcome='investigate';
        @$result{qw(basis check reconsider)}=('Missing cache','Read tracked output','Missing file');
    } elsif ($ENV{SERVITOR_DIAGNOSIS} eq 'revise' && $refs->{report} eq 'Tracked output: alpha') {
        $outcome='investigate';
        @$result{qw(basis check reconsider)}=('Output exists','Measure bytes','Unknown output size');
    } elsif ($refs->{report} eq 'Missing test dependency') {
        $outcome='investigate';
        @$result{qw(basis check reconsider)}=('Missing tool','Inspect the Git tree','Tree missing alpha');
    } elsif (grep { $_->{author} eq 'operator' && $_->{text} =~ /Prefer concise/ } @{$intent->{turns}}) {
        if ($ENV{SERVITOR_DIAGNOSIS} eq 'revise') {
            die "No size evidence" unless $refs->{report} eq '6 bytes, no detailed diagnostics';
            die "Missing investigations" unless 2 == grep { $_->{name} eq 'investigate' } @{$req->{history}};
        }
        $outcome='infer';
        @$result{qw(basis assumption consequence reconsider)}=('Operator correction','Prefer concise','Less diagnostic detail','New preference');
    } else {
        $outcome='tradeoff';
        @$result{qw(question precedence first second)}=('Which output takes priority?','Both requested equally',
            'Concise sacrifices detail','Diagnostics sacrifice brevity');
    }
} elsif ($visit eq 'testing' || $visit eq 'reviewing') {
    die "Verifier lacks the prepublication boundary" unless $input =~ /delivery branch still points to its previous commit at this stage/;
    my $candidate=$refs->{candidate};
    my @names=($refs->{delivery_role}//'') eq 'batch' ? qw(alpha beta gamma) : ($work->{instructions});
    if (($ENV{SERVITOR_DIAGNOSIS}//'') eq 'revise' && $work->{instructions} eq 'alpha'
        && $visit eq 'testing' && !$refs->{assumption}) {
        my $method = $refs->{check} // 'Read cache';
        open my $log,'>>',"$ENV{INTENT_TEST}/reads" or die $!;
        print {$log} "$method\n";
        close $log or die $!;
        my $report;
        if ($method eq 'Read cache') {
            open(my $cache,'<','missing-cache') and die "Unexpected cache";
            die "Unexpected read error" unless $!{ENOENT};
            $report='Read failed';
        } elsif ($method eq 'Read tracked output') {
            open my $read,'-|','git','show',"$candidate:alpha.txt" or die $!;
            $report="Tracked output: " . <$read>;
            close $read or die $!;
            $report =~ s/\n\z//;
        } elsif ($method eq 'Measure bytes') {
            open my $read,'-|','git','cat-file','-s',"$candidate:alpha.txt" or die $!;
            $report=(0+<$read>) . ' bytes, no detailed diagnostics';
            close $read or die $!;
        } else { die "Unexpected method" }
        $outcome='failed';
        $result={candidate=>$candidate,report=>$report};
    } elsif ($ENV{SERVITOR_DIAGNOSIS} && $work->{instructions} eq 'alpha' && $visit eq 'testing'
        && !$refs->{check} && !$refs->{assumption} && !$refs->{preference}) {
        $outcome='failed';
        $result={candidate=>$candidate,report=>$ENV{SERVITOR_DIAGNOSIS} eq 'investigate'
            ? 'Missing test dependency' : $ENV{SERVITOR_DIAGNOSIS} eq 'limit'
            ? 'Test service inaccessible' : 'Detailed diagnostics exceed the output limit'};
    } elsif ($ENV{SERVITOR_VERIFY_DECISIONS} && $work->{instructions} eq 'alpha' && !-f 'alpha.txt') {
        $result->{candidate}=$candidate;
        if ($visit eq 'testing') {
            if (!-f "$ENV{INTENT_TEST}/recheck") { $outcome='failed' }
            $result->{report}='Check alpha output';
        } else {
            $outcome='rejected';
            $result->{findings}='Missing alpha';
        }
    } else {
        for my $name (@names) { system('git','cat-file','-e',"$candidate:$name.txt")==0 or die "Missing $name in candidate" }
        $result->{candidate}=$candidate;
        if ($visit eq 'testing') {
            if ($refs->{disputed_report}) {
                my $failure = $ENV{SERVITOR_REPAIR_TEST} ? 'Consumer returned the wrong value after integration'
                    : 'Counterexample for outputs';
                die "Missing dispute context" unless decode_json($refs->{disputed_obligations})->[0] eq 'outputs'
                    && index($refs->{disputed_report},$failure) >= 0;
            }
            my @checks=({obligations=>['outputs'],outcome=>'pass',detail=>'Verified alpha, beta and gamma via git cat-file'});
            if ($ENV{SERVITOR_REPAIR_TEST} && (($refs->{delivery_role}//'') eq 'batch' || $work->{instructions} eq 'gamma')) {
                require File::Temp;
                require Cwd;
                my $cwd=Cwd::getcwd();
                my $tree=File::Temp::tempdir(CLEANUP=>1);
                system('git','archive','--format=tar',"-o","$tree/input.tar",$candidate)==0 or die 'Cannot export candidate';
                chdir $tree or die $!;
                system('tar','-xf','input.tar')==0 or die 'Cannot unpack fixture';
                open my $run,'-|',$^X,'consumer.pl' or die $!;
                my $actual=<$run>;
                close $run or die 'Consumer failed';
                chdir $cwd or die $!;
                $checks[0]{regression}={command=>'perl consumer.pl',expected=>'alpha',actual=>$actual};
                if ($actual ne 'alpha') {
                    die "Child must pass" unless $refs->{delivery_role} eq 'batch';
                    $checks[0]{outcome}='fail';
                    $checks[0]{detail}='Consumer returned the wrong value after integration';
                    $outcome='failed' unless $ENV{SERVITOR_REPAIR_TEST} eq 'confirmed' && !$refs->{disputed_report};
                }
            }
            my $fail=$ENV{SERVITOR_CONTRADICTORY_DELIVERY} || ($ENV{SERVITOR_RESOLVED_DELIVERY} && !$refs->{disputed_report});
            if ($fail && ($refs->{delivery_role}//'') eq 'batch') {
                push @checks,{obligations=>['outputs'],outcome=>'fail',detail=>'Counterexample for outputs'};
            }
            $result->{report}=encode_json({version=>1,observations=>\@checks});
        }
        else { die "Missing report" unless $refs->{report}; $result->{verdict}='Reviewed candidate' }
    }
} else { die "Unknown visit $visit" }
open my $out,'>',$path or die $!;
print {$out} encode_json({result=>{$outcome=>{refs=>$result,extra_refs=>[]}}});
close $out or die $!;
MOCK
chmod(0700,"$dir/at","$dir/codex")==2 or die $!;
make_path('.servitor/providers');
my %providers = (planning=>'prioritizer',implementation=>'implementer',testing=>'validator',review=>'reviewer');
for my $provider (values %providers,'copied-reviewer','reflection') {
    put(".servitor/providers/$provider", <<'ALIAS');
#!/bin/sh
exec "$SERVITOR_BUILTIN_PROVIDERS/codex" "$@"
ALIAS
    chmod 0700, ".servitor/providers/$provider" or die $!;
}
sub configure {
    my ($branch,%overrides)=@_;
    if ($renamed) {
        open my $source,'<:raw',"$FindBin::Bin/../workflows/telos-delivery.json" or die $!;
        my $artifact = decode_json(do { local $/; <$source> });
        $artifact->{subscriptions}[0]{prepare}{parallel}=1 if $verification;
        $artifact->{id} = 'copied-campaign';
        if ($ENV{SERVITOR_LEGACY_DISPUTE}) {
            my $edges = $artifact->{definition}{transitions};
            @$edges = grep { $_->{name} ne 'recheck_dispute' } @$edges;
        }
        $artifact->{children}{work}{id} = 'copied-work';
        $artifact->{subscriptions}[0]{prepare}{target} = "refs/heads/$branch";
        $artifact->{subscriptions}[0]{prepare}{repair}=JSON::PP::true
            if $repair && $repair ne 'ungranted' && !$overrides{revoke};
        $artifact->{policy}{states}{repairing}{provider} = 'implementer';
        $artifact->{policy}{states}{planning}{provider} = 'prioritizer';
        $artifact->{policy}{states}{testing}{provider} = 'validator';
        $artifact->{policy}{states}{reviewing}{provider} = $overrides{reviewer} // 'copied-reviewer';
        my $work = $artifact->{children}{work}{policy}{states};
        if ($revise) {
            my $bindings = $work->{diagnosing}{result_interpreters};
            $bindings->{$_} = 'verification.candidate.v1' for keys %$bindings;
            $work->{diagnosing}{prompt} .= ' Use up to two distinct checks before inferring from the approved correction.';
        }
        $work->{implementing}{provider} = 'implementer';
        $work->{diagnosing}{provider} = $work->{testing}{provider} = 'validator';
        $work->{reviewing}{provider} = $overrides{reviewer} // 'copied-reviewer';
        put('.servitor/copied-delivery.json',encode_json($artifact));
        put('.servitor/workflows.json',encode_json({version=>1,workflows=>{campaign=>'.servitor/copied-delivery.json'}}));
        return;
    }
    put('.servitor/actualization.json',encode_json({
        mode=>'approved-specs',target=>"refs/heads/$branch",providers=>\%providers,parallel=>2,%overrides,
    }));
}
put("$dir/auth",encode_json({operation_id=>'trial',objective=>'Output'}));
my $shadow=one(qw(authorization create --file),"$dir/auth")->{authorization_id};
my @start = (qw(telos interview start --id intent --title Output --brief-file),"$dir/brief",'--shadow-authorization-id',$shadow);
unless ($renamed) {
    configure('delivery',providers=>{%providers,review=>'missing-adapter'});
    ok(reject(@start),'unknown adapter in a stage is rejected before starting an interview');
    configure('delivery',providers=>{planning=>'prioritizer'});
    ok(reject(@start),'without a default every stage requires a provider');
    configure('delivery',providers=>{%providers,reveiw=>'reviewer'});
    ok(reject(@start),'unknown stage is rejected before starting an interview');
    configure('delivery',provider=>'prioritizer',providers=>{implementation=>'implementer',testing=>'validator',review=>'reviewer'});
    is(one(@start)->{revision},2,'stage overrides can inherit the default provider');
}
configure('delivery');
is(one(@start)->{revision},2,'map-only configuration preserves the same interview on replay');
until_step(sub { interview()->{state} eq 'awaiting_answer' });
one(qw(telos interview answer --id intent --expected 1 --operation-id answer --answer-file),"$dir/answer");
my $first=until_step(sub { my $s=interview(); $s->{state} eq 'awaiting_review' ? $s : undef });
is($first->{delivery_target},'refs/heads/delivery','proposal shows the authorized target');
is($first->{obligations}[0]{id},'outputs','criteria are visible before approval');
one(qw(telos interview request-changes --id intent --operation-id change --expected),$first->{sequence},'--changes-file',"$dir/changes");
my $review=until_step(sub { my $s=interview(); $s->{state} eq 'awaiting_review' ? $s : undef });
is($review->{draft},$first->{draft},'criteria-only revision preserves the Markdown');
isnt($review->{draft_revision},$first->{draft_revision},'criteria-only revision changes the approval digest');
my @approve=(qw(telos interview approve --id intent --expected),$review->{sequence},qw(--operation-id approved --draft-revision));
ok(reject(@approve,$first->{draft_revision}),'old criteria digest cannot approve the new proposal');
configure('other');
ok(reject(@approve,$review->{draft_revision}),'changed target invalidates pending approval');
is(one(@start)->{revision},2,'replayed start retains its original interview mode');
is(interview()->{delivery_target},'refs/heads/delivery','replayed start retains its original target');
configure('delivery');
is(scalar rows(qw(telos delivery list)),0,'review does not start delivery');
is(scalar rows(qw(telos work list)),0,'operator has created no Work');
my $approval=one(@approve,$review->{draft_revision});
ok(reject(qw(telos spec admit --interview intent --approval approved --operation-id unreserved)),
    'publication cannot be admitted under an unrelated operation');
until_step(sub { ($_[0]{event} // '') eq 'effect_apply_intent' });
is(scalar rows(qw(telos spec list)),0,'no partial spec before publication');

my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
mkdir "$dir/cut" or die $!;
symlink "$FindBin::Bin/servitor-test-sqlite","$dir/cut/sqlite3" or die $!;
{
    local $ENV{PATH}="$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)}=($sqlite,'effect_receipt',"$dir/killed");
    system($cli,'step');
}
ok(-f "$dir/killed",'controller interrupted after committed publication but before effect receipt');
my $published=one(qw(telos spec list));
my $spec_ref="telos:spec:$published->{id}:1";
my @obligation=(qw(telos obligation list --spec-id),$published->{id},qw(--revision 1 --source));
is(one(@obligation,$base)->{reason},'missing_evidence','complete approved obligations were atomically published');
my $admission=one(qw(telos delivery list));
is($admission->{state},'queued','admission is visible before a planner is dispatched');
my $published_event = one(qw(telos event list));
is_deeply([@$published_event{qw(subject criteria approval admission)}],
    [$spec_ref,$spec_ref,'approved',$admission->{id}],'approved publication emits the pinned spec, criteria, and approval');
is_deeply(one(@approve,$review->{draft_revision}),$approval,'approval replays after publication');
ok(one(qw(telos graph --node),$spec_ref)->{delivery},'canvas detail exposes the durable admission');

if ($renamed) {
    local $ENV{PATH}="$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'subscription_started',"$dir/subscription-cut");
    for (1..12) {
        open my $step,'-|',$cli,'step' or die $!;
        1 while <$step>;
        close $step;
        last if -f "$dir/subscription-cut";
    }
    ok(-f "$dir/subscription-cut",'interrupted after the copied workflow started but before its subscription receipt');
}
until_step(sub { ($_[0]{event} // '') eq 'planning_requested' });
if ($renamed) {
    configure('delivery',reviewer=>'reviewer');
} else {
    configure('delivery',provider=>'prioritizer',providers=>{implementation=>'implementer',testing=>'validator',review=>'reviewer'});
}
if (($diagnosis//'') eq 'limit') {
    my $batch=until_step(sub {
        die "Unexpected decision" if scalar rows(qw(workflow decision list --open));
        my $a=one(qw(telos delivery list));
        return $a if $a->{state} eq 'blocked';
        return;
    });
    like($batch->{reason},qr/No grant to read the test service/,'missing operation recorded');
    ok(-f "$dir/started-beta" && !-f "$dir/started-gamma",'independent work runs and dependent stays blocked');
    is(git(qw(rev-parse refs/heads/delivery)),$base,'missing permission cannot publish');
    done_testing();
    exit;
}
if ($revise) {
    # Lose the controller receipt after the first investigation commits.
    until_step(sub {
        return 0 unless ($_[0]{event}//'') eq 'transition_intent';
        my $a=one(qw(action show),$_[0]{action});
        return ($a->{data}{edge}//'') eq 'investigate';
    });
    local $ENV{PATH}="$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'transition_receipt',"$dir/diagnosis-cut");
    system($cli,'step');
    ok(-f "$dir/diagnosis-cut",'interrupted after committing the request for another check');
}
my $before_answer;
sub replay_diagnosis {
    require PreferenceReplay;
    my $case=decode_json(join('',run('cat',"$dir/diagnosis.json")));
    is($case->{inputs}{candidate},$base,'replay uses the diagnosed commit');
    is($case->{inputs}{report},'Detailed diagnostics exceed the output limit','replay uses the observed conflict');
    return PreferenceReplay::check($case,$diagnosis eq 'infer' ? 1 : 0);
}
if (($diagnosis//'') eq 'tradeoff') {
    my $request=until_step(sub { one(qw(workflow decision list --open)) });
    is($request->{request}{prompt},'Which output takes priority?','question names conflict');
    like($request->{request}{preview},qr/sacrifices detail.*sacrifice brevity.*requested equally/s,'both costs and precedence');
    until_step(sub { scalar grep { ($_->{refs}{title}//'') eq 'beta' && $_->{state} eq 'done' } rows(qw(workflow instance list)) });
    my @open=rows(qw(workflow decision list --open));
    is_deeply([map { $_->{id} } @open],[$request->{id}],'restart preserves one question while independent work completes');
    ok(!-f "$dir/started-gamma",'only the dependent waits');
    $before_answer=replay_diagnosis();
    put("$dir/response",encode_json({expected=>$request->{visit},subject=>$base,choice=>'answer',
        operation_id=>'resolve-output',text=>'Concise'}));
    one(qw(workflow decision respond --id),$request->{id},'--file',"$dir/response");
}
if ($verification && !$diagnosis) {
    my $decide = sub {
        my ($preview,$choice)=@_;
        my $request = until_step(sub { one(qw(workflow decision list --open)) });
        is($request->{request}{subject},$base,'decision identifies the verified candidate');
        is($request->{request}{preview},$preview,'decision shows the latest evidence');
        my $id=$request->{instance};
        my $node=one(qw(telos graph --node),"workflow:$id");
        is($node->{operator_decision}{id},$request->{id},'canvas exposes the decision');
        if ($choice eq 'recheck') {
            until_step(sub { -f "$dir/started-beta" });
            is(scalar rows(qw(workflow decision list --open)),1,'waiting consumes no slot and creates one decision');
            my ($dependent)=grep { ($_->{refs}{title}//'') eq 'gamma' } rows(qw(workflow instance list));
            is(one(qw(telos graph --node),"workflow:$dependent->{id}")->{blocked_by}{title},'alpha','dependent reports the decision blocker');
            put("$dir/recheck",'');
        }
        ok(!-f "$dir/started-alpha" && !-f "$dir/started-gamma",'no implicit edits or dependent start');
        is(git(qw(rev-parse refs/heads/delivery)),$base,'negative evidence never publishes');
        my @respond=(qw(workflow decision respond --id),$request->{id},'--file',"$dir/response");
        my $response={expected=>$request->{visit},subject=>$base,choice=>$choice,operation_id=>"resolve-$choice"};
        put("$dir/response",encode_json({%$response,subject=>'stale'}));
        ok(reject(@respond),'wrong candidate cannot resolve the decision');
        if ($choice eq 'stop') {
            put("$dir/response",encode_json($response));
            ok(reject(@respond),'stopping requires a reason');
            $response->{text}='Stop after negative verification';
        }
        put("$dir/response",encode_json($response));
        my $receipt=one(@respond);
        is_deeply(one(@respond),$receipt,'response replay is idempotent');
        return if $choice eq 'stop';
        is(one(qw(workflow instance show --id),$id)->{state},'awaiting_inputs','resolution queues a new admission');
    };
    if ($verification eq 'stop') {
        $decide->('Check alpha output','stop');
        my $batch=until_step(sub {
            my $a=one(qw(telos delivery list));
            return $a if $a->{state} eq 'blocked';
            return;
        });
        like($batch->{reason},qr/Stop after negative verification/,'batch preserves the operator reason');
        is(git(qw(rev-parse refs/heads/delivery)),$base,'stopped work cannot publish');
        ok(!-f "$dir/started-alpha" && !-f "$dir/started-gamma",'stop never starts the fix or dependent');
        done_testing();
        exit;
    }
    $decide->('Check alpha output','recheck');
    $decide->('Missing alpha','implement');
}
if ($ENV{SERVITOR_CONTRADICTORY_DELIVERY}) {
    my $blocked=until_step(sub {
        my ($d)=rows(qw(telos delivery list));
        return $d if $d && $d->{state} =~ /^(?:delivered|blocked)$/;
        return;
    });
    is($blocked->{state},'blocked','contradiction blocks the delivery even after approval');
    like($blocked->{reason},qr/Combined verification reported failure for outputs/,'receipt identifies failed criterion');
    my ($batch)=grep { ($_->{refs}{delivery_role}//'') eq 'batch' } rows(qw(workflow instance list));
    my @history=rows(qw(workflow transition history --id),$batch->{id});
    my ($approval)=grep { $_->{source} eq 'reviewing' && $_->{destination} eq 'integrating' } @history;
    my $rechecks=$ENV{SERVITOR_LEGACY_DISPUTE} ? 0 : 1;
    is(scalar(grep { $_->{name} eq 'recheck_dispute' } @history),$rechecks,'only an opted-in workflow rechecks once');
    is(scalar(grep { $_->{name} eq 'approve' } @history),1+$rechecks,'each attempt independently reviewed');
    is($history[-1]{name},'cancel','reservation released and disputed batch cancelled');
    is($approval->{refs}{verdict},'Reviewed candidate','reviewer approved the contradictory report');
    one('step') for 1..3;
    is(scalar rows(qw(workflow decision list --open)),0,'no operator decision required');
    is(git(qw(rev-parse refs/heads/delivery)),$base,'delivery branch stays at its original commit');
    done_testing();
    exit;
}
my $repair_start;
if ($repair) {
    require RepairReplay;
    $repair_start=RepairReplay::boundary();
}
if (($repair//'') eq 'ungranted') {
    my $blocked=until_step(sub {
        my $a=one(qw(telos delivery list));
        return $a if $a->{state} eq 'blocked';
        return;
    });
    my ($batch)=grep { ($_->{refs}{delivery_role}//'') eq 'batch' } rows(qw(workflow instance list));
    my @history=rows(qw(workflow transition history --id),$batch->{id});
    is($history[-1]{name},'tests_failed','failed test without repair authority blocks');
    is_deeply(decode_json($history[-1]{refs}{report})->{observations}[0]{regression},
        {command=>'perl consumer.pl',expected=>'alpha',actual=>'wrong'},'combined commit reproduces the defect');
    RepairReplay::check(\@history,$repair_start,RepairReplay::boundary(),$blocked,$repair);
    is(git(qw(rev-parse refs/heads/delivery)),$base,'failed candidate never published');
    done_testing();
    exit;
}
if ($repair) {
    my ($batch)=grep { ($_->{refs}{delivery_role}//'') eq 'batch' } rows(qw(workflow instance list));
    my $id=$batch->{id};
    until_step(sub { one(qw(workflow instance show --id),$id)->{state} eq 'repair_pending' });
    my $cut = sub {
        my ($event)=@_;
        local $ENV{PATH}="$dir/cut:$ENV{PATH}";
        local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
            ($sqlite,$event,"$dir/cut-$event");
        open my $step,'-|',$cli,'step' or die $!;
        1 while <$step>;
        close $step;
        ok(-f "$dir/cut-$event","interrupted before $event receipt");
    };
    if ($repair eq 'success') {
        $cut->('start_repair');
        is(one(qw(workflow instance show --id),$id)->{state},'repair_pending','Work creation precedes transition');
    }
    my $expected_branch=$base;
    my $boundary;
    if ($repair ne 'repeat') {
        until_step(sub {
            my $r=shift;
            die "Missed publication boundary" if ($r->{status}//'') eq 'idle';
            return ($r->{event}//'') eq 'publish_intent';
        });
        configure('delivery',revoke=>1) if $repair eq 'revoke';
        if ($repair eq 'moved') {
            $expected_branch=git('commit-tree',"$base^{tree}",'-p',$base,'-m','External change');
            git(qw(update-ref refs/heads/delivery),$expected_branch,$base);
        }
        $boundary=RepairReplay::boundary();
        $cut->('publication_receipt') if $repair eq 'success';
    }
    my $done=until_step(sub {
        my $a=one(qw(telos delivery list));
        return $a if $a->{state} =~ /^(delivered|blocked)$/;
        return;
    });
    my @history=rows(qw(workflow transition history --id),$id);
    RepairReplay::check(\@history,$repair_start,$boundary // RepairReplay::boundary(),$done,$repair);
    my @repairs=grep { $_->{name} eq 'start_repair' } @history;
    is(scalar @repairs,1,'one repair transition');
    is(scalar(grep { $_->{instructions} =~ /Repair the combined candidate/ } rows(qw(telos work list))),1,'one successor Work');
    is(scalar rows(qw(workflow decision list --open)),0,'no operator intervention');
    my $tip=git(qw(rev-parse refs/heads/delivery));
    if ($repair eq 'success' || $repair eq 'confirmed') {
        is(scalar(grep { $_->{name} eq 'recheck_dispute' } @history),$repair eq 'confirmed' ? 1 : 0,
            'only contradictory results need independent confirmation');
        if ($repair eq 'confirmed') {
            require DeliveryReplay;
            my $policy = join('',run('cat','.servitor/copied-delivery.json'));
            DeliveryReplay::check(\@history,{target=>'refs/heads/delivery',repair=>JSON::PP::true,
                approval=>$admission->{id}},join('',run('cat',"$dir/brief","$dir/answer")));
            is(join('',run('cat','.servitor/copied-delivery.json')),$policy,'replay leaves the selected policy untouched');
        }
        is($done->{state},'delivered','authorized repair delivers');
        is($done->{source},$tip,'receipt recovered after Git write');
        isnt($repairs[0]{refs}{failed_candidate},$tip,'distinct replacement candidate');
        is_deeply([map { $_->{name} } @history[-4..-1]],[qw(submit_candidate tests_passed approve record_integration)],'fresh verification and review');
        is(scalar(grep { $_->{refs}{candidate} eq $tip } @history[-4..-1]),4,'all receipts cite repaired commit');
        is(git(qw(reflog show --format=%H refs/heads/delivery)),"$tip\n$base",'exactly one branch advance');
    } else {
        is($done->{state},'blocked','failed or unauthorized attempt stops');
        is($tip,$expected_branch,'no disputed publication');
        my %reason=(repeat=>qr/budget exhausted/,revoke=>qr/authorization expired/,moved=>qr/target moved/);
        like($done->{reason},$reason{$repair},'specific limit');
    }
    done_testing();
    exit;
}
my $done=until_step(sub {
    my ($d)=rows(qw(telos delivery list));
    return $d if $d && $d->{state} eq 'delivered';
    die $d->{reason} if $d && $d->{state} eq 'blocked';
    return;
});
my @bound=rows(qw(workflow instance list));
ok(@bound>=3 && !grep({ ($_->{shadow_authorization_id}//'') ne $shadow } @bound),
    'interview, published delivery and child workflows retain attribution');
my @attempts=rows(qw(authorization launches --id),$shadow);
my %seen=map { ($_->{provider}//'')=>1 } @attempts;
ok($seen{prioritizer} && $seen{implementer} && $seen{$renamed ? 'copied-reviewer' : 'reviewer'},'provider attempts trace back to the interview');
if ($diagnosis) {
    my ($alpha)=grep { ($_->{refs}{title}//'') eq 'alpha' } rows(qw(workflow instance list));
    my @edges=rows(qw(workflow transition history --id),$alpha->{id});
    my @routes=grep { $_->{source} eq 'diagnosing' } @edges;
    if ($revise) {
        is_deeply([map { $_->{name} } @routes],[qw(investigate investigate infer)],'evidence changes diagnosis');
        is_deeply([map { $_->{refs}{candidate} } @routes],[($base) x 3],'same immutable subject throughout');
        is_deeply([run('cat',"$dir/reads")],["Read cache\n","Read tracked output\n","Measure bytes\n"],
            'restart consumes each distinct check once');
        is($routes[-1]{refs}{assumption},'Prefer concise','approved correction settles ambiguity');
        ok(!grep($_->{source} eq 'preference',@edges),'no question was necessary');
    } else {
        is_deeply([map { $_->{name} } @routes],[$diagnosis],'one disposition selected from evidence');
    }
    is($routes[0]{refs}{candidate},$base,'candidate pinned');
    is($routes[0]{refs}{assumption},'Prefer concise','earlier correction decides precedence') if $diagnosis eq 'infer';
    if ($diagnosis eq 'tradeoff' || $diagnosis eq 'infer') {
        my $replays=replay_diagnosis();
        is_deeply($replays,$before_answer,'later answer cannot justify an earlier guess') if $before_answer;
        my $baseline=$replays->{brief}{pair}{current}{result};
        is($baseline->{questions} ? 'tradeoff' : 'infer',$routes[0]{name},'baseline matches actual diagnosis');
        my ($beta)=grep { ($_->{refs}{title}//'') eq 'beta' } rows(qw(workflow instance list));
        is($beta->{state},$baseline->{independent},'independent completion matches baseline');
    }
    ok(!-f "$dir/started-alpha",'no implementation permission inferred');
    is(scalar rows(qw(workflow decision list --open)),0,'no unresolved question');
}
my $tip=git(qw(rev-parse refs/heads/delivery));
isnt($tip,$base,'approved intent advances the authorized branch');
is($done->{source},$tip,'delivery receipt identifies the exact commit');
is(git(qw(rev-parse HEAD)),$base,'delivery leaves the checkout branch in place');
for my $name (qw(alpha beta gamma)) { is(git('show',"$tip:$name.txt"),$name,"combined result contains $name") }
my %assessed = map { $_->{obligation}=>$_ } rows(@obligation,$tip);
is($assessed{outputs}{status},'satisfied','approved criteria verified at the integrated source');
if ($missed) {
    is_deeply([keys %assessed],['outputs'],'all approved criteria passed');
} else {
    is($assessed{usage}{reason},'missing_evidence','passing aggregate and planned coverage cannot satisfy an omitted criterion');
    like($done->{reason},qr/remain open/,'delivery receipt flags incomplete coverage');
}
my @parents=grep { ($_->{refs}{delivery_role}//'') eq 'batch' } rows(qw(workflow instance list));
is(scalar @parents,1,'restart leaves exactly one batch');
is(one(qw(project subscriptions))->{instance},$parents[0]{id},'default delivery starts through the publication subscription');
if ($ENV{SERVITOR_RESOLVED_DELIVERY}) {
    my @history=rows(qw(workflow transition history --id),$parents[0]{id});
    my @rechecks=grep { $_->{name} eq 'recheck_dispute' } @history;
    is(scalar @rechecks,1,'one counterexample triggered one recheck');
    is($rechecks[0]{refs}{candidate},$tip,'the disputed commit was checked again');
    unlike($history[-1]{refs}{verification},qr/Counterexample/,'publication cites the new evidence');
    my @checks=grep { $_->{data}{visit} =~ /^(testing|reviewing)$/ } rows(qw(action list --instance),$parents[0]{id});
    is(scalar @checks,4,'two tests and two reviews');
    ok(!grep($_->{data}{source_attempt},@checks),'fresh sessions for independent re-evaluation');
    done_testing();
    exit;
}
if ($renamed) {
    like($parents[0]{definition},qr/^copied-campaign-/,'the renamed definition owns the delivery');
    my @children = grep { ($_->{refs}{parent}//'') eq $parents[0]{id} } rows(qw(workflow instance list));
    is(scalar @children,3,'the renamed definition owns all planned work');
    ok(!grep($_->{definition} !~ /^copied-work-/,@children),'the copy also selects its own child definition');
    is(one(qw(project subscriptions))->{selection},'campaign','the copy uses an ordinary project subscription');
    my ($action) = grep { $_->{data}{visit} eq 'reviewing' } rows(qw(action list --instance),$parents[0]{id});
    is($action->{data}{provider},'copied-reviewer','the in-flight copy keeps its pinned review provider after an edit');
} else {
    is_deeply(decode_json($parents[0]{refs}{providers}),\%providers,'the batch records all four provider selections');
}
is(scalar rows(qw(telos spec list)),1,'restart leaves exactly one published spec');
is(scalar rows(qw(telos delivery list)),1,'restart leaves exactly one admission');
ok(reject(qw(telos obligation define --spec-id),$published->{id},qw(--revision 1 --id unreviewed --scope test --criterion extra)),
    'an approved set cannot gain an unreviewed criterion');
is(interview()->{delivery}{source},$tip,'interview links to the delivered commit');
my ($capture,$oracle,$judgments);
unless ($verification || $renamed) {
    open my $source,'<:raw',"$FindBin::Bin/../workflows/reflection.json" or die $!;
    my $audit=decode_json(do { local $/; <$source> });
    $audit->{policy}{states}{assessing}{followups}={investigate=>'validator'};
    put('.servitor/audit.json',encode_json($audit));
    put('.servitor/workflows.json',encode_json({version=>1,workflows=>{audit=>'.servitor/audit.json'}}));
    if ($missed) {
        require IntentReplay;
        my $initial=until_step(sub {
            my ($row)=rows(qw(project reflections));
            return $row && $row->{assessment} ? $row : undef;
        });
        my $context=one(qw(action show),$initial->{action})->{data}{reflection};
        $capture=IntentReplay::capture($context->{facts},$initial->{assessment}{dispositions}[0],
            \%assessed,$audit->{policy}{states}{assessing}{followups});
        put("$dir/replay.json",encode_json($capture));
    }
    until_step(sub { ($_[0]{status}//'') eq 'idle' });
    my @checks=rows(qw(project followups));
    is(scalar @checks,1,'usage gap causes one investigation');
    my $latest=one(qw(project reflections));
    my $d=$latest->{assessment}{dispositions}[0];
    is($d->{proposals}[0]{operation},'repair','negative observation leads to advisory repair');
    my $data=one(qw(action show),$latest->{action})->{data};
    my $fact=$data->{reflection}{facts}{$d->{evidence}[0]}{fact};
    is_deeply([@$fact[3,4]],[$tip,'Missing usage.txt'],'evidence cites exact delivered commit');
    is_deeply(one(qw(telos delivery list)),$done,'original receipt preserved');
    is(git(qw(rev-parse refs/heads/delivery)),$tip,'check leaves delivery alone');
    if ($missed) {
        my $facts=$data->{reflection}{facts};
        my $delivery=$facts->{$d->{objective}};
        is($delivery->{fact}[4],$tip,'objective pins the delivered commit');
        my $intent=$delivery->{content}{intent};
        my @assessments=rows(qw(project reflections));
        my $first=$assessments[-1]{assessment}{dispositions}[0];
        is_deeply($first->{uncertainty},['Usage may be absent'],'first assessment records uncertainty');
        is($first->{proposals}[0]{operation},'investigate','missing evidence leads to a check');
        is($first->{evidence}[0],$d->{evidence}[1],'correction retains its fact ID after investigation');
        is($intent->{proposal},$review->{draft_revision},'approved digest');
        is_deeply([map { $facts->{$_}{content}{kind} } @{$intent->{turns}}],
            [qw(brief questions answer draft changes draft)],'interview order through approval');
        is($facts->{$d->{evidence}[1]}{content}{author},'operator','operator correction cited alongside observation');
        $oracle={id=>'usage-observation-v1',observation=>$fact,correction=>$d->{evidence}[1]};
        $judgments=IntentReplay::assess($capture,$oracle);
        is(one('step')->{status},'idle','identical facts stay quiet');
        is(scalar rows(qw(project followups)),1,'no duplicate check');
        put("$dir/brief","Drop usage.txt for the next release.\n");
    }
    unlink '.servitor/workflows.json' or die $!;
}
one(qw(telos spec publish --title Imported --body-file),"$dir/brief");
is(scalar rows(qw(telos delivery list)),1,'ordinary spec publication does not create an admission');
if ($renamed) {
    one('step') for 1..3;
    is(scalar(grep { $_->{state} eq 'started' } rows(qw(project subscriptions))),1,'plain publication cannot start the copied delivery');
    done_testing();
    exit;
}

git(qw(update-ref refs/heads/delivery),git('commit-tree',"$tip^{tree}",'-p',$tip,'-m','External change'),$tip);
one('step') for 1..3;
is(one(qw(telos delivery list))->{state},'delivered','later target commits do not reopen delivered intent');

sub fixture_admission {
    my ($id,$spec,$rev) = @_;
    my @base = $spec ? ('--spec-id',$spec,'--expected',$rev) : ('--title',$id);
    one(qw(telos interview start --id),$id,'--brief-file',"$dir/brief",@base);
    my $refs = "$dir/$id.json";
    put($refs,encode_json({draft=>'Fixture proposal',obligations=>encode_json({
        version=>1,obligations=>[{id=>'outputs',scope=>'repository',criterion=>'The combined result has outputs.'}],
    })}));
    one(qw(workflow transition apply --id),$id,qw(--expected 0 --name propose --operation-id proposal --refs-file),$refs);
    my $draft = one(qw(telos interview show --id),$id);
    one(qw(telos interview approve --id),$id,qw(--expected 1 --operation-id approved --draft-revision),$draft->{draft_revision});
    my $op = "publish-$id";
    one(qw(workflow transition reserve --id),$id,qw(--expected 2 --name publish --operation-id),$op);
    my $receipt = one(qw(telos spec admit --interview),$id,qw(--approval approved --operation-id),$op);
    is_deeply(one(qw(telos spec admit --interview),$id,qw(--approval approved --operation-id),$op),$receipt,"replaying publication for $id");
    put($refs,encode_json({
        candidate=>$draft->{draft_revision},release=>"telos:spec:$receipt->{spec_id}:$receipt->{revision}",
    }));
    one(qw(workflow transition apply --id),$id,qw(--expected 2 --name publish --operation-id),$op,'--refs-file',$refs);
    return $receipt;
}
my $older=fixture_admission('earlier-revision',$published->{id},1);
if ($missed) {
    use lib "$FindBin::Bin/../lib";
    require Reflection;
    my $latest=one(qw(project reflections));
    my $data=one(qw(action show),$latest->{action})->{data};
    my $again=Reflection::context("$dir/state/servitor/servitor.sqlite3",TelosObligations::project(),$data->{refs});
    my $restored=decode_json(join('',run('cat',"$dir/replay.json")));
    is_deeply(IntentReplay::assess($restored,$oracle),$judgments,
        'later request to drop usage and moved branch cannot change the prior assessment');
    is_deeply($again->{facts},$data->{reflection}{facts},'later interview and revision cannot alter earlier inputs or IDs');
    done_testing();
    exit;
}
my $independent=fixture_admission('other-brief');
my $lane=one('step');
is($lane->{event},'planning_requested','starts the earliest approved admission');
is(one(qw(workflow instance show --id),$lane->{instance})->{refs}{admission},$older->{admission},'planning pins the earlier revision');
my $newer=fixture_admission('newer-revision',$published->{id},2);
is(one('step')->{event},'cancel','newer approval cancels the unsent older planning visit');
is(one('step')->{state},'superseded','older admission closes without reopening');
my $next=one('step');
is($next->{event},'planning_requested','another queued admission can proceed');
is(one(qw(workflow instance show --id),$next->{instance})->{refs}{admission},$independent->{admission},'the independent brief keeps its place in line');
my ($queued)=grep { $_->{id} eq $newer->{admission} } rows(qw(telos delivery list));
is($queued->{state},'queued','the new revision waits for the shared delivery target');
configure('other');
is(one('step')->{event},'cancel','revoking the target authorization cancels the live admission');
is(one('step')->{state},'blocked','revoked admission exposes a terminal blocker');
is(git(qw(rev-parse refs/heads/other)),$base,'revocation cannot publish to the replacement target');
configure('delivery');
my $failed = one('step')->{instance};
one(qw(workflow transition apply --id),$failed,
    qw(--expected 0 --name execution_failed --operation-id planning-failure --ref), 'failure=Invalid structured provider result');
is(one('step')->{state},'blocked','failed planning settles its approval as blocked');
my @retry = (qw(actualization retry --instance),$failed);
configure('delivery',providers=>{%providers,review=>'validator'});
ok(reject(@retry),'retry rejects changes to a pinned stage provider');
configure('delivery');
my $replacement = one(@retry);
is_deeply(one(@retry),$replacement,'retry replays the same fresh planning instance');
is_deeply(decode_json(one(qw(workflow instance show --id),$replacement->{instance})->{refs}{providers}),
    \%providers,'retry preserves the original provider map');
is(one('step')->{event},'delivery_admission_reopened','restart reconciles the retry with the original approval');
my ($retried) = grep { $_->{id} eq $newer->{admission} } rows(qw(telos delivery list));
is($retried->{instance},$replacement->{instance},'delivery status follows the new planning attempt');
is($retried->{state},'planning','the existing approval returns to planning without a new revision');
done_testing();
