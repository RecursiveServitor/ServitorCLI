package ProjectResolutions;
use strict;
use warnings;
use Encode qw(decode FB_CROAK LEAVE_SRC);
use JSON::PP ();
use DeliveryEvidence ();
use ProjectCorrections ();
use ProjectWorkflows ();
use StateDB ();
use TelosContracts ();
use TelosObligations ();
use TelosWork ();

sub encode { TelosContracts::serialize($_[0]) }
sub quote { TelosObligations::quote($_[0]) }
my $json = JSON::PP->new;

# A blocked implementation can stop before it reaches any delivery check.
# Use its last applied transition and the policy pinned at selection time.
sub blocked {
    my ($db,$project,$visit) = @_;
    my $id = quote($visit->{id});
    my $actions = StateDB::query($db,"SELECT id AS action,sequence+1 AS step,
        json_extract(data,'\$.visit') AS visit,
        json_extract(data,'\$.transition.refs.candidate') AS candidate,
        json_extract(data,'\$.transition.refs.gap') AS gap
        FROM actions WHERE project=$project AND instance=$id AND state='applied'
        ORDER BY sequence",1);
    my $stop = $actions->[-1];
    return unless $stop && $stop->{step} == $visit->{sequence};
    my %candidates = map { $_->{candidate}=>1 } grep { defined $_->{candidate} } @$actions;
    my ($reason) = split /\r?\n/,($stop->{gap}//''),2;
    $reason //= '';
    $reason = substr($reason,0,497).'...' if length($reason)>500;
    return {action=>$stop->{action},visit=>$stop->{visit},candidates=>[sort keys %candidates],
        (length $reason ? (reason=>$reason) : ())};
}

sub policy {
    my ($base) = @_;
    my $policy = ProjectWorkflows::pinned_policy($base->{instance}) or return;
    my @stages = values %{$policy->{states}};
    return if grep { $_->{effect} || $_->{job} || $_->{handoff} || $_->{decision} } @stages;
    my @rules = map { $_->{delivery_check} } grep { $_->{delivery_check} } @stages;
    return unless @rules == 1 && $rules[0]{kind} =~ /\A(?:git_commit|artifact)\z/
        && @{$rules[0]{obligations}//[]};
    return $rules[0];
}

# Validate both publication bindings, then replay the source report under
# the original obligation list. Only an operator can judge free-text intent.
sub scope {
    my ($report,$base,$item,$instances,$sources,$rule) = @_;
    my $check = $item->{checks}[-1];
    my $stop = $base->{blocked};
    my $order = $sources->{order};
    return unless $order->{$stop->{action}} && ($order->{$check->{action}}//0) > $order->{$stop->{action}};
    return unless $base->{selection} eq $item->{selection} && $check->{kind} eq $rule->{kind}
        && encode([sort @{$check->{obligations}}]) eq encode([sort @{$rule->{obligations}}]);
    return if grep { $_ ne $check->{candidate} } @{$stop->{candidates}};
    my ($old,$new) = map { $instances->{$_->{instance}}{refs} } ($base,$item);
    for my $record ($old,$new,$check) {
        return if grep { ($record->{$_}//'') ne $report->{$_} } qw(spec approval publisher publication);
    }
    return unless ($old->{technical}//'[]') eq ($new->{technical}//'[]')
        && ($old->{requested_work}//'') eq ($base->{requested_work}//'')
        && ($new->{requested_work}//'') eq $item->{requested_work}
        && ($check->{requested_work}//'') eq $item->{requested_work};
    return unless eval { DeliveryEvidence::publication($old) && DeliveryEvidence::publication($new) };
    my $request = $old->{work_request} ? $json->decode($old->{work_request}) : undef;
    my $source = $json->decode($new->{work_request});
    if ($request) {
        return unless $request->{kind} eq 'correction' && encode($request->{pins}) eq encode($source->{pins});
        return unless current($base->{requested_work});
    }
    my ($status,undef,$links) = DeliveryEvidence::report_evidence($new,$check->{candidate},
        {verification=>$check->{verification}},{%$rule,contract_coverage=>'complete'});
    return unless $status eq 'verified' && $links && @{$links->{observations}}
        && !grep { $_->{outcome} ne 'pass' } @{$links->{observations}};
    return unless encode($links->{observations}) eq encode($check->{observations})
        && encode($links->{coverage}) eq encode($check->{coverage});
    # A narrowly scoped Work check can pass while omitting parts of the
    # original Project. Derive the target's required entities independently.
    return unless eval { DeliveryEvidence::coverage($old,'complete',$json->decode($check->{verification})); 1 };
    my $evidence = $sources->{verified}{$check->{action}};
    unless ($evidence) {
        return unless TelosWork::is_open($item->{requested_work});
        return {needs_acceptance=>$item->{requested_work}};
    }
    return unless $evidence->{ref} eq $item->{requested_work} && $evidence->{record} eq $new->{work_request}
        && $evidence->{note} eq encode(ProjectCorrections::note($item));
    return {version=>1,(map { $_=>$report->{$_} } qw(spec approval publication publisher)),
        selection=>$base->{selection},instance=>$base->{instance},blocked=>$stop,
        definition=>$base->{definition},revision=>$base->{revision},kind=>$rule->{kind},
        obligations=>$rule->{obligations},technical=>$json->decode($old->{technical}//'[]'),
        ($request ? (requested_work=>$base->{requested_work},request=>$request) : ()),
        verification=>{%{ProjectCorrections::note($item)},request=>$source,
            evidence=>$evidence->{id},authority=>$evidence->{authority},rationale=>$evidence->{rationale},
            findings_digest=>TelosObligations::digest($links)}};
}

sub current_condition {
    my ($ref) = @_;
    return "EXISTS (SELECT 1 FROM telos_work WHERE project=".TelosObligations::project()
        ." AND ref=".quote($ref)." AND revision=current_revision AND state IN ('open','accepted'))";
}

sub current {
    return TelosObligations::read_rows("SELECT ".current_condition($_[0])." AS valid")->[0]{valid};
}

sub decision {
    my ($id) = @_;
    my $row = TelosObligations::read_rows("SELECT scope,authority,rationale,decided_at FROM delivery_resolutions
        WHERE project=".TelosObligations::project()." AND instance=".quote($id))->[0] or return;
    $row->{scope} = $json->decode($row->{scope});
    return $row;
}

# Project the link again on each read. A saved decision cannot make missing
# bytes, superseded requests or stale acceptance evidence usable again.
sub review {
    my ($db,$project,$report,$instances,$load,$previews) = @_;
    my @items = @{$report->{workflows}};
    for my $base (@items) {
        next unless $base->{status} eq 'incomplete' && !@{$base->{checks}} && !$base->{previous};
        my $id = $base->{instance};
        my $visit = $instances->{$id};
        next unless $visit->{terminal} && ($visit->{outcome}//'') eq 'blocked';
        my $saved = decision($id);
        $base->{resolution} = $saved if $saved;
        my $stop = blocked($db,$project,$visit) or next;
        $base->{blocked} = $stop;
        my $rule = policy($base) or next;
        $base->{required} = {kind=>$rule->{kind},obligations=>$rule->{obligations}};
        my @matches;
        for my $item (@items) {
            next unless $item->{status} eq 'verified' && $item->{requested_work};
            my $scope = scope($report,$base,$item,$instances,$load->(),$rule) or next;
            my $last = $item->{checks}[-1];
            my $action = $last->{action};
            my $match = {instance=>$item->{instance},requested_work=>$item->{requested_work},
                action=>$action,candidate=>$last->{candidate}};
            if ($scope->{needs_acceptance}) {
                $match->{next} = 'Review the source Work for acceptance with telos work accept --verified-delivery.';
            } else {
                my $digest = 'sha256:'.TelosObligations::digest($scope);
                if ($saved && encode($saved->{scope}) eq encode($scope)) {
                    $base->{covered_by} = {%$match,evidence=>$scope->{verification}{evidence},decision=>$digest};
                }
                $match->{preview} = ['servitor','project','resolve-delivery','--instance',$id,'--verification',$action];
                $previews->{$id}{$action} = {scope=>$scope,digest=>$digest,
                    observations=>$last->{observations},coverage=>$last->{coverage}} if $previews;
            }
            push @matches,$match;
        }
        $base->{later_verifications} = \@matches if @matches;
        next if $base->{covered_by};
        $base->{next} = $saved ? 'Previously accepted evidence no longer applies. Inspect the source verification.'
            : @matches ? 'Review the later verification and decide separately for this selection.'
            : 'Request verification of the pinned obligations under this publication and selection. Preserve any retained candidate.';
    }
}

sub resolve {
    my ($db,$project,$opts) = @_;
    require ProjectDeliveries;
    my ($id,$action) = @$opts{qw(instance verification)};
    die "Supply --instance ID and --verification ACTION from project deliveries\n"
        unless defined $id && defined $action;
    my %previews;
    ProjectDeliveries::reports($db,$project,undef,undef,undef,\%previews);
    my $preview = $previews{$id}{$action}
        or die "No matching accepted verification for this blocked selection. Inspect project deliveries.\n";
    if (!defined $opts->{accept}) {
        my $prior = decision($id);
        die "Review the scope first and pass --accept DIGEST to record a decision\n"
            if defined $opts->{authority} || defined $opts->{'rationale-file'};
        $preview->{decision} = $prior if $prior;
        return $preview;
    }
    die "Delivery resolution requires an operator context\n"
        if defined $ENV{SERVITOR_EXECUTOR_REQUEST} || defined $ENV{SERVITOR_RUN_ID};
    die "Scope changed or digest mismatch. Review the current preview.\n" unless $opts->{accept} eq $preview->{digest};
    my $authority = decode('UTF-8',$opts->{authority}//'',FB_CROAK | LEAVE_SRC);
    die "Supply --authority REF and --rationale-file PATH\n"
        unless TelosObligations::text($authority) && defined $opts->{'rationale-file'};
    open my $fh,'<:raw',$opts->{'rationale-file'} or die "Read rationale: $!\n";
    my $bytes = do { local $/; <$fh> // '' };
    close $fh or die "Read rationale: $!\n";
    my $reason = decode('UTF-8',$bytes,FB_CROAK);
    die "Supply a nonempty rationale\n" unless TelosObligations::text($reason);
    my $scope = $preview->{scope};
    my $target = quote($id);
    my $body = quote(encode($scope));
    my $who = quote($authority);
    my $why = quote($reason);
    my $guard = $scope->{requested_work}
        ? StateDB::guard('delivery_work_changed',current_condition($scope->{requested_work})) : '';
    TelosObligations::transact($guard."
        INSERT INTO delivery_resolutions VALUES($project,$target,$body,$who,$why,unixepoch())
        ON CONFLICT(project,instance) DO NOTHING;"
        .StateDB::guard('delivery_resolution_conflict',"EXISTS (SELECT 1 FROM delivery_resolutions
            WHERE project=$project AND instance=$target AND scope=$body AND authority=$who AND rationale=$why)"));
    return {digest=>$preview->{digest},decision=>decision($id)};
}

1;
