package WorkflowRecovery;
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use ExecutionResult ();
use WorkflowPublication ();

sub uuid {
    return defined($_[0]) && !ref($_[0]) && $_[0] =~ /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/;
}

sub mode {
    my ($state,$d,$blocker) = @_;
    return if $state eq 'admission_wait' || $state eq 'admission_reclaim';
    return 'investigating' if $state eq 'recovery_checkpoint';
    return 'investigating' if $state =~ /\Arecovery_(?:queued|running)\z/;
    return 'investigate' if $state eq 'recovery_blocked';
    return 'retry' if $state eq 'failed' || ($blocker && $state eq 'preparation_blocked');
    return 'continue' if $blocker && $state !~ /\A(?:recorded|applied|superseded|recovery_decision)\z/;
    return;
}

# A missing runner can settle during investigation or after it blocks.
# Only an explicit Retry may replace that invocation. Never adopt the
# investigator's proposed output in place of a fresh check.
sub can_retest {
    my ($d,$settled) = @_;
    return $d->{scheduled} && $d->{run_id} && $d->{delivery_check}
        && $d->{recovery_policy}{read_only} && !$d->{recovery_policy}{verify}
        && !$d->{task} && !$d->{effect} && !$d->{publication} && $settled->($d);
}

# Give every view of the same retry the same operation UUID. Replaying a
# copied command can then recover a lost receipt. Only render typed tokens.
sub retry_command {
    my ($id,$visit,$attempt) = @_;
    return unless uuid($id) && uuid($attempt) && defined($visit) && $visit =~ /\A[0-9]{1,18}\z/;
    my $hex = sha256_hex("servitor action retry $id $visit $attempt");
    my $operation = join '-',substr($hex,0,8),substr($hex,8,4),'8'.substr($hex,13,3),
        'a'.substr($hex,17,3),substr($hex,20,12);
    return "servitor action retry --id $id --expected $visit --attempt $attempt --operation-id $operation";
}

sub descriptor {
    my ($action,$current) = @_;
    my ($d,$state) = @$action{qw(data state)};
    my $mode = mode($state,$d,$action->{blocker}) or return;
    my $retry = {action=>$action->{id},visit=>0+$action->{sequence},
        attempt=>$d->{retry_token} // ($d->{recovery} // {})->{id} // $d->{launch_id} // $action->{id},
        available=>($current && !$d->{archive} && $mode ne 'investigating') ? JSON::PP::true : JSON::PP::false,
        reason=>!$current ? 'This workflow visit has ended.'
            : $mode eq 'investigating' ? 'Servitor is investigating the previous attempt.'
            : $action->{blocker}};
    if ($retry->{available}) {
        my $command = retry_command(@$retry{qw(action visit attempt)});
        $retry->{command} = $command if defined $command;
    }
    return $retry;
}

# Only consider a settled, measured, read-only failure with a matching usage receipt.
sub repeated_tools {
    my ($d,$state,$attempt,$usage) = @_;
    return unless $state eq 'failed' && $d->{scheduled} && $d->{recovery_policy}{read_only}
        && !$d->{recovery_policy}{verify} && !$d->{delivery_check} && !$d->{work} && !$d->{task}
        && !$d->{effect} && !$d->{publication} && !$d->{repetition_escalated}
        && $d->{authorization_id} && $d->{executor_route} && !$d->{executor_route}{git_write}
        && $attempt->{run_id} eq $d->{launch_id} && $attempt->{attempt_id} eq $d->{attempt_id}
        && defined $attempt->{ended_at} && ($attempt->{exit_status}//0) != 0
        && $usage && $usage->{state} eq 'reported' && $usage->{provider} eq $attempt->{provider}
        && $usage->{run} eq $d->{launch_id} && $usage->{attempt} eq $d->{attempt_id}
        && ($usage->{authorization_id}//'') eq $d->{authorization_id};
    my $metrics=$usage->{metrics};
    return unless ($metrics->{repetition_warnings}//0)>0 && ($metrics->{repetition_exhausted}//0)==1;
    return unless @{$usage->{units}//[]} && !grep { !exists $metrics->{$_} } @{$usage->{units}};
    return $d->{executor_route}{profile};
}

# Only a final scheduler attempt can establish a timeout.
sub timed_out {
    my ($data,$state,$attempt) = @_;
    my $rule = $data->{delivery_check} // $data->{read_only_deadline} or return;
    return unless exists $rule->{attempt_timeout_seconds};
    return unless $state eq 'failed' && $data->{scheduled} && $data->{recovery_policy}{read_only}
        && !$data->{task} && !$data->{recovery_policy}{verify}
        && !$data->{effect} && !$data->{publication}
        && $attempt->{run_id} eq $data->{launch_id} && $attempt->{attempt_id} eq $data->{attempt_id}
        && defined $attempt->{ended_at} && ($attempt->{exit_status}//0) == 124
        && ($attempt->{timed_out_after_seconds}//0) == $rule->{attempt_timeout_seconds};
    return $rule->{attempt_timeout_seconds};
}

# Only a settled read-only check can be repeated after a lost or invalid
# result. Ambiguous writes and live attempts still require investigation.
sub missing_verification {
    my ($data,$settled,$reason,$run_state) = @_;
    return if defined($run_state) && $run_state ne 'failed';
    return unless $settled && $data->{delivery_check} && $data->{recovery_policy}{read_only}
        && !$data->{task} && $data->{attempt_id};
    return {outcome=>'incomplete',refs=>{gap=>"Missing verification result. $reason"}};
}

sub delivery_outcome {
    my ($outcome,$prior,$limit) = @_;
    return 'unresolved' if $outcome =~ /\A(?:incomplete|repair)\z/ && $prior >= $limit;
    return $outcome;
}

sub contract {
    return {completed=>[qw(report result)],retry=>['report'],
        resume=>[qw(report checkpoint)],decision=>[qw(report question)],unknown=>['report']};
}

sub finding {
    my ($result) = @_;
    return unless ExecutionResult::valid_result($result);
    my $required = contract()->{$result->{outcome}} or return;
    return if grep { !exists $result->{refs}{$_} } @$required;
    return $result;
}

# Workspace observations may have advanced since the original attempt.
sub retained_checkpoint {
    my ($data,$workspace) = @_;
    my $revision = $data->{workspace_revision};
    return unless $data->{task} && defined($revision) && length($revision)
        && $workspace && $workspace->{state} eq 'open' && !$workspace->{owner}
        && ($workspace->{revision} // '') eq $revision;
    return $revision;
}

# Interpret a parsed finding against independent observations. The controller
# owns verifier invocation, reservation, workspace handoff and durable writes.
sub disposition {
    my ($d,$finding,$evidence) = @_;
    my ($kind,$refs) = @$finding{qw(outcome refs)};
    my $blocked = {operation=>'block',reason=>$refs->{report}};
    if ($d->{effect} || $d->{publication}) {
        my $actual = $evidence->{observation} // {};
        if ($d->{effect}) {
            return {operation=>'effect',receipt=>$actual}
                if WorkflowPublication::effect_matches($d->{effect},$actual);
        } elsif (($actual->{state} // '') eq 'present' && $actual->{result}) {
            return {operation=>'publication',result=>$actual->{result}};
        }
        return {operation=>'retry'} if ($actual->{state} // '') eq 'absent';
    } elsif ($d->{failure}{settled} && $kind =~ /\A(?:completed|retry|resume)\z/) {
        my $verified = $evidence->{verification};
        return $blocked unless $verified && ($verified->{verified} // '') eq $kind;
        return {operation=>'retry'} if $kind eq 'retry';
        my $checkpoint = retained_checkpoint($d,$evidence->{workspace});
        if ($kind eq 'resume') {
            return {operation=>'block',reason=>'Recovered checkpoint does not match the recorded workspace revision'}
                unless defined($checkpoint) && $checkpoint eq $refs->{checkpoint}
                    && ($verified->{checkpoint} // '') eq $checkpoint;
            return {operation=>$d->{recovery_policy}{resume} ? 'resume' : 'checkpoint',checkpoint=>$checkpoint};
        }
        my $result = $verified->{result};
        return {operation=>'block',reason=>'Recovered result violates the original outcome contract'}
            unless ExecutionResult::matches_outcome($d,$result);
        my $copy = {%$result,refs=>{%{$result->{refs}}}};
        my $edge = $d->{outcomes}{$copy->{outcome}};
        if ($d->{task} && defined($edge) && $edge eq $d->{candidate_transition}) {
            return {operation=>'block',reason=>'Recovered candidate does not match the recorded checkpoint'}
                unless defined($checkpoint) && ($copy->{refs}{candidate} // $checkpoint) eq $checkpoint;
            $copy->{refs}{candidate} = $checkpoint;
        }
        $copy->{role_bundle_digest} = $d->{role_binding}{digest} if $d->{role_binding};
        return {operation=>'complete',result=>$copy};
    }
    if ($kind eq 'decision') {
        my $policy = !$d->{reserved} && $d->{recovery_policy}{decision};
        return {operation=>'decision',standalone=>!$policy,request=>{%{$policy || {}},
            prompt=>$refs->{question},preview=>$refs->{report},subject=>$d->{recovery}{source}}};
    }
    return $blocked;
}

1;
