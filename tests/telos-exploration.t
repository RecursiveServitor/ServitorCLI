#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use TelosExploration ();
use WorkflowCheck ();
use TelosAuthority ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
my $json = JSON::PP->new->canonical;
sub put {
    my ($file,$body,$executable) = @_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$file or die $! if $executable;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($event) = @_;
    for (1..80) {
        my $step = one('step');
        my $got = $step->{event}//$step->{status}//'';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery|idle/;
    }
    die "Never reached $event\n";
}

chdir $dir or die $!;
local $ENV{FIXTURE} = $dir;
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('fixture',<<'SCRIPT',1);
#!/bin/sh
set -eu
cat >/dev/null
printf '%s' "$SERVITOR_READ_ONLY" > "$FIXTURE/read-only"
cp "$FIXTURE/result" "$SERVITOR_RESULT_FILE"
SCRIPT
sub read_json {
    open my $fh,'<:raw',$_[0] or die $!;
    return decode_json(do { local $/; <$fh> });
}
one(qw(init --provider mock --executable fixture --subscription));
my $registry = read_json('.servitor/workflows.json');
$registry->{workflows}{sketch} = delete $registry->{workflows}{explore};
my $intake = read_json($registry->{workflows}{telos});
$intake->{policy}{states}{exploration}{handoff}{selection} = 'sketch';
put($registry->{workflows}{telos},$intake);
put('.servitor/workflows.json',$registry);
ok(one(qw(workflow check telos))->{ok} && one(qw(workflow check sketch))->{ok},'the Project can rename exploration');
my $brief = 'Show me a prototype of the field guide.';
my $proposal = {draft=>"Mushroom guide \x{2014} beginners",assumptions=>'The reader has no microscope.',
    instructions=>'Sketch one entry.',criteria=>'Include a visual cue.'};
sub explore {
    my ($input) = @_;
    put('result',{outcome=>'explore',refs=>{request=>$json->encode($input),
        candidate=>'forged',approval=>'forged',requested_work=>'forged'}});
}
sub decision {
    my $step = until_event('decision_requested');
    return one(qw(workflow decision show --id),$step->{decision});
}
sub respond {
    my ($q,$choice,$op,$comment,$subject) = @_;
    put('response',{expected=>$q->{visit},subject=>$subject//$q->{request}{subject},operation_id=>$op,
        choice=>$choice,defined $comment ? (text=>$comment) : ()});
    return one(qw(workflow decision respond --id),$q->{id},qw(--file response));
}
sub adapter {
    my ($op,$intent) = @_;
    my ($status,$out,$err) = WorkflowCheck::command(encode_json($intent),$intent->{adapter},$op);
    die $err if $status;
    return decode_json($out);
}
put('brief',{id=>'intro',title=>'Guide',brief=>$brief});
explore({%$proposal,assumptions=>' '});
one(qw(project brief --file brief));
my $root = one(qw(project specification));
my $run = one(qw(workflow instance show --id intro))->{authorization_id};
ok($run,'the brief has its own Run');
until_event('transition_receipt');
my $bad = one(qw(workflow transition history --id intro));
like($bad->{refs}{diagnostic},qr/assumptions/,'missing assumptions go back to Telos');
is(scalar rows(qw(telos work list)),0,'no work on invalid input');
explore($proposal);
my $id = until_event('successor_started')->{detail};
my $flow = one(qw(workflow instance show --id),$id);
is($flow->{authorization_id},$run,'exploration retains the original grants');
ok(!exists $flow->{refs}{approval},'no approval crosses this handoff');
my $apply = until_event('effect_apply_intent');
my $effect = one(qw(action show),$apply->{action})->{data}{effect};
is(adapter('observe',$effect)->{state},'absent','nothing recorded yet');
my $receipt = adapter('apply',$effect);
is_deeply(adapter('apply',$effect),$receipt,'replay returns the same Work');
is($receipt->{release},$flow->{refs}{requested_work},'recording binds the Work from intake');
my $sample = "## A field mark\n\nCompare gills and pores.";
put('result',{outcome=>'shown',refs=>{sample=>$sample,preview=>'forged',subject=>'forged'}});
my $review = decision();
is($review->{instance},$id,'feedback belongs to this experiment');
is(read_json('read-only'),1,'provider receives a read-only request');
my $preview = $review->{request}{preview};
like($preview,qr/\Q$sample\E/,'the sample is visible');
like($preview,qr/\Q$proposal->{assumptions}\E/,'assumptions visible in the decision');
is($review->{request}{subject},'sha256:'.sha256_hex(encode_utf8($preview)),'decision binds exact preview');
my @work = rows(qw(telos work list));
is(scalar @work,1,'one exploratory Work item after recovery');
my $w = $work[0];
is($w->{spec_id},$root->{spec_id},'same provisional Project');
ok(!defined $w->{spec_revision},'no invented publication number');
like($w->{draft_ref},qr/^telos:draft:\Q$root->{spec_id}\E:[0-9a-f]{64}$/,'content-addressed draft');
my $resolved = one(qw(telos resolve --ref),$w->{ref});
is($resolved->{spec_body},$proposal->{draft},'resolve returns provisional text');
is($resolved->{work_request}{snapshot}{assumptions},$proposal->{assumptions},'provisional assumptions pinned');
is($resolved->{work_request}{snapshot}{brief},$brief,'brief retained');
is($resolved->{work_request}{draft_ref},$w->{draft_ref},'request cites its own snapshot');
my $snapshot = one(qw(telos graph --node),$w->{draft_ref});
is($snapshot->{snapshot}{draft},$proposal->{draft},'draft node is inspectable');
my $trace = one(qw(trace --work),$w->{ref});
is($trace->{work}{spec_ref},$w->{draft_ref},'trace points to the draft');
is_deeply($trace->{work}{origin},{map { $_=>$w->{work_request}{$_} } qw(kind mode interview visit)},
    'exploration trace points to the interview without copying a draft or inventing approval');
is($trace->{visits}[0]{next}{actor},'operator','workflow is parked on feedback');
is(one('step')->{status},'idle','feedback holds the experiment across restarts');
eval { respond($review,'comment','wrong','Changed premise.','sha256:'.('0' x 64)) };
ok($@,'wrong preview rejected');
my $feedback = 'Include a hand lens as an option.';
respond($review,'comment','respond',$feedback);
my $return = until_event('successor_started')->{detail};
my $interview = one(qw(workflow instance show --id),$return);
is($interview->{authorization_id},$run,'return keeps the same Run');
is_deeply([@{$interview->{refs}}{qw(draft_id exploration_work exploration_feedback exploration_preview exploration_subject)}],
    [$root->{spec_id},$w->{ref},$feedback,$preview,$review->{request}{subject}],'Telos receives exact feedback and subject');
is_deeply(one(qw(project specification)),$root,'feedback never publishes');
is(scalar rows(qw(telos event list)),0,'no publication event');
is(scalar rows(qw(project deliveries)),0,'no delivery claim');
# A second snapshot can answer a factual question without another decision.
explore({%$proposal,mode=>'research',draft=>'Guide with an optional hand lens.',
    assumptions=>'The existing guide might contain glossary terms.',instructions=>'Check the glossary.'});
my $research = until_event('successor_started')->{detail};
my $finding = 'The glossary has no entry for magnification.';
put('result',{outcome=>'shown',refs=>{sample=>$finding,feedback=>'forged'}});
my $again = until_event('successor_started')->{detail};
my $findings = one(qw(workflow instance show --id),$again)->{refs};
like($findings->{exploration_preview},qr/\Q$finding\E/,'research returns findings directly');
is($findings->{exploration_subject},'sha256:'.sha256_hex(encode_utf8($findings->{exploration_preview})),
    'findings preserve the exact digest');
ok(!exists $findings->{exploration_feedback},'research cannot forge operator feedback');
is(scalar rows(qw(workflow decision list)),1,'no operator decision for research');
my $second = one(qw(telos resolve --ref),$findings->{exploration_work});
isnt($second->{draft_ref},$w->{draft_ref},'two snapshots share a Project without sharing assumptions');
is($second->{spec_id},$w->{spec_id},'same Project specification');
is($second->{work_request}{mode},'research','the request records the research route');
is(one(qw(workflow instance show --id),$research)->{authorization_id},$run,'research stays in the same Run');
is(scalar rows(qw(telos event list)),0,'research grants no approval');
put('result',{outcome=>'ready',refs=>{authority=>$json->encode(TelosAuthority::empty()),
    contracts=>$json->encode(TelosContracts::empty()),intent=>'A guide with optional magnification',
    basis=>$feedback,deliverables=>'Field guide'}});
until_event('successor_started');
put('result',{outcome=>'propose',refs=>{draft=>'A guide with an optional hand lens.'}});
my $approval = decision();
is(scalar rows(qw(telos spec list)),0,'approval is still required');
respond($approval,'approve','publish');
until_event('subscription_started');
my $spec = one(qw(telos spec show --id),$root->{spec_id});
is($spec->{revision},1,'only approval yields a published revision');
is($spec->{body},$approval->{request}{preview},'publication reflects the later review');
is_deeply(one(qw(telos resolve --ref),$w->{ref}),$resolved,'draft Work never rebinds to the publication');
is_deeply(adapter('observe',$effect),$receipt,'prior acknowledgement remains recoverable');
is(scalar rows(qw(telos work list --spec-id),$root->{spec_id},qw(--spec-revision 1)),0,'draft Work excluded from published revision');
ok(!one(qw(project deliveries))->{pending_work},'draft request cannot become a delivery obligation');
my $db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
my ($status,$out) = WorkflowCheck::command('','sqlite3',$db,'PRAGMA foreign_key_check;');
is_deeply([$status,$out],[0,''],'foreign keys intact after exploration and approval');
done_testing;
