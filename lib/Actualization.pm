package Actualization;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use File::Temp;
use JSON::PP;
use ProjectScope;
use Authorization ();
use WorkflowComposition ();
use ObligationEvidence ();
use DeliveryAdmission ();
use WorkflowStatus ();
use WorkflowStore ();
use ProjectWorkflows ();
use ProviderAdapter ();
use Runs;
use ServitorRunner;
use TelosDelivery;
use TelosInterview ();
use TelosObligations qw();

our $parent = 'telos-actualization';
our $child = 'telos-planned-work';
my $json = JSON::PP->new->canonical->utf8;
my $root = $TelosInterview::root;
sub call { TelosInterview::rows(@_) }
sub one { my ($result) = call(@_); return $result }
sub identifier {
    my $value = TelosObligations::digest([ProjectScope::key(),@_]);
    return join '-',substr($value,0,8),substr($value,8,4),substr($value,12,4),substr($value,16,4),substr($value,20,12);
}
sub read_json { $json->decode(utf8::is_utf8($_[0]) ? encode_utf8($_[0]) : $_[0]) }
sub refs_json { my $copy=$json->encode($_[0]); return Encode::decode_utf8($copy) }
sub parse_ref {
    my ($branch) = @_;
    return defined($branch) && !ref($branch) && $branch =~ m{\Arefs/heads/[a-zA-Z0-9][a-zA-Z0-9_./-]*\z}
        && $branch !~ m{\Arefs/heads/servitor/};
}
my @provider_stages = qw(planning implementation testing review);
my %provider_stage = map { $_=>1 } @provider_stages;

sub recorded_providers {
    my ($refs) = @_;
    return read_json($refs->{providers}) if exists $refs->{providers};
    return {map { $_=>$refs->{provider} } @provider_stages};
}

sub provider_refs {
    my ($providers) = @_;
    my $default = $providers->{planning};
    return {provider=>$default} unless grep { $providers->{$_} ne $default } @provider_stages;
    return {providers=>refs_json($providers)};
}

sub same_providers {
    my ($cfg,$refs) = @_;
    my $providers = recorded_providers($refs);
    return !grep { $cfg->{providers}{$_} ne $providers->{$_} } @provider_stages;
}

sub legacy_configuration {
    my $path = Runs::project() . '/.servitor/actualization.json';
    return unless -e $path;
    my $cfg = ServitorRunner::read_record($path);
    die "Actualization requires a Git Project\n" unless ProjectScope::key() =~ /\Agit:/;
    die "Invalid actualization configuration\n" unless ref($cfg) eq 'HASH'
        && (exists($cfg->{mode}) ? ($cfg->{mode} // '') eq 'approved-specs' && !exists($cfg->{spec_id})
            : TelosObligations::token($cfg->{spec_id})) && parse_ref($cfg->{target});
    my $overrides = exists($cfg->{providers}) ? $cfg->{providers} : {};
    die "Actualization providers must be an object\n" unless ref($overrides) eq 'HASH';
    for my $stage (sort keys %$overrides) {
        die "Unknown actualization provider stage '$stage'\n" unless $provider_stage{$stage};
    }
    if (exists $cfg->{provider}) {
        die "Invalid default actualization provider\n" unless ProviderAdapter::available($cfg->{provider});
    }
    my %checked = exists($cfg->{provider}) ? ($cfg->{provider}=>1) : ();
    my %providers;
    for my $stage (@provider_stages) {
        my $name = exists($overrides->{$stage}) ? $overrides->{$stage} : $cfg->{provider};
        die "Missing actualization provider for $stage\n" unless defined $name;
        die "Invalid actualization provider for $stage\n"
            unless !ref($name) && ($checked{$name} ||= ProviderAdapter::available($name));
        $providers{$stage} = $name;
    }
    $cfg->{providers} = \%providers;
    $cfg->{parallel} //= 2;
    die "Invalid actualization parallel limit\n" unless $cfg->{parallel} =~ /\A[1-9][0-9]?\z/;
    return $cfg;
}
sub is_parent {
    my ($i) = @_;
    return $i->{definition} eq $parent || ($i->{refs}{delivery_role}//'') eq 'batch';
}
sub is_child {
    my ($i) = @_;
    return $i->{definition} eq $child || ($i->{refs}{delivery_role}//'') eq 'work';
}
sub validate_subscription {
    my ($artifact,$sub) = @_;
    my $op = $sub->{prepare};
    die "Invalid delivery subscription preparation\n" unless ref($op) eq 'HASH'
        && ($op->{operation}//'') eq 'telos.delivery' && parse_ref($op->{target})
        && ($op->{parallel}//'') =~ /\A[1-9][0-9]?\z/
        && ($sub->{inputs}{admission}//'') eq 'admission' && ($sub->{inputs}{spec}//'') eq 'subject'
        && TelosObligations::token($op->{child}) && $artifact->{children}{$op->{child}};
    die "Invalid delivery repair grant\n" if exists($op->{repair}) && !JSON::PP::is_bool($op->{repair});
    die "Repair requires a scheduled implementation provider\n"
        if $op->{repair} && !$artifact->{policy}{states}{repairing}{provider};
}
# A project opts in on the subscription. Pin the entire writer stage so
# changing the adapter or its instructions cannot widen an existing grant.
sub repair_digest {
    my ($op,$states) = @_;
    return unless $op->{repair};
    return TelosObligations::digest($states->{repairing});
}

sub providers_in {
    my ($artifact,$sub) = @_;
    my $states = $artifact->{policy}{states};
    my $work = $artifact->{children}{$sub->{prepare}{child}}{policy}{states};
    return {planning=>$states->{planning}{provider},implementation=>$work->{implementing}{provider},
        testing=>$work->{testing}{provider},review=>$work->{reviewing}{provider}};
}
sub configuration {
    my ($registry) = @_;
    $registry //= ProjectWorkflows::configuration();
    my $selection = ProjectWorkflows::delivery_selection($registry);
    return legacy_configuration() unless $selection;
    die "Actualization requires a Git Project\n" unless ProjectScope::key() =~ /\Agit:/;
    my $policy = $selection->{subscription}{prepare};
    my $providers = providers_in(@$selection{qw(artifact subscription)});
    return {mode=>'approved-specs',target=>$policy->{target},parallel=>$policy->{parallel},
        repair_digest=>scalar repair_digest($policy,$selection->{artifact}{policy}{states}),
        providers=>$providers,selection=>$selection->{selection}};
}
sub compatibility_workflow {
    my $path = Runs::project() . '/.servitor/actualization.json';
    return unless -e $path;
    my $cfg = legacy_configuration();
    return unless $cfg->{mode};
    my $artifact = ProjectWorkflows::artifact('builtin:telos-delivery');
    my ($sub) = @{$artifact->{subscriptions}};
    @{$sub->{prepare}}{qw(target parallel)} = @$cfg{qw(target parallel)};
    my $work = $artifact->{children}{$sub->{prepare}{child}}{policy}{states};
    my $states = $artifact->{policy}{states};
    set_legacy_providers($states,$work,$cfg->{providers});
    $artifact->{compatibility} = 1;
    return $artifact;
}
sub set_legacy_providers {
    my ($states,$work,$providers) = @_;
    $states->{planning}{provider} = $providers->{planning};
    $work->{diagnosing}{provider} = $providers->{testing} if $work->{diagnosing};
    $work->{implementing}{provider} = $providers->{implementation};
    $states->{repairing}{provider} = $providers->{implementation} if $states->{repairing};
    $states->{testing}{provider} = $work->{testing}{provider} = $providers->{testing};
    $states->{reviewing}{provider} = $work->{reviewing}{provider} = $providers->{review};
}
sub approval_target {
    my $cfg = configuration();
    return ($cfg && $cfg->{mode}) ? $cfg->{target} : undef;
}

sub authorized_policy {
    my ($cfg,$refs) = @_;
    return unless $cfg && $cfg->{target} eq $refs->{target}
        && ($refs->{admission} ? $cfg->{mode} : ($cfg->{spec_id} // '') eq $refs->{spec_id});
    return if $refs->{repair_digest} && ($cfg->{repair_digest}//'') ne $refs->{repair_digest};
    return ($cfg->{selection} // '') eq $refs->{delivery_selection} if defined $refs->{delivery_selection};
    return same_providers($cfg,$refs);
}

my %provider_key = (planning=>'planning',implementing=>'implementation',testing=>'testing',reviewing=>'review');
sub provider_key { return $provider_key{$_[0]} }

sub retry_providers {
    my ($instance) = @_;
    return providers_from_history([call('workflow','transition','history','--id',$instance->{id})]);
}

sub providers_from_history {
    my ($history) = @_;
    my ($resume) = grep { $_->{name} eq 'resume_delivery' && exists $_->{refs}{retry_providers} }
        reverse @$history;
    return $resume ? read_json($resume->{refs}{retry_providers}) : undef;
}

sub authorized {
    my ($refs,$instance) = @_;
    my $batch = $refs->{parent} ? one('workflow','instance','show','--id',$refs->{parent}) : $instance;
    if ($batch && !$refs->{admission} && (my $providers = retry_providers($batch))) {
        $refs = {%$refs,providers=>refs_json($providers)};
    }
    my $cfg = configuration();
    return unless authorized_policy($cfg,$refs);
    if ($instance && $instance->{state} eq 'repairing' && is_parent($instance)) {
        return unless $refs->{repair_digest} && $refs->{admission}
            && (TelosObligations::head($refs->{target})//'') eq $refs->{base_commit};
    }
    if ($refs->{admission}) {
        my $a = TelosObligations::admission($refs->{spec_id},$refs->{spec_revision});
        return unless $a && $a->{id} eq $refs->{admission} && $a->{state} eq 'queued'
            && !rejection_reason($cfg,$a);
    }
    return 1 unless $refs->{parent};
    return $batch->{state} eq 'executing';
}
sub git {
    my (@args) = @_;
    open my $fh,'-|','git',@args or die "git: $!";
    local $/;
    my $out = <$fh> // '';
    return unless close $fh;
    $out =~ s/\n\z//;
    return $out;
}
sub merge {
    my ($left,$right) = @_;
    return $left if $left eq $right || defined git('merge-base','--is-ancestor',$right,$left);
    return $right if defined git('merge-base','--is-ancestor',$left,$right);
    my $tree = git('merge-tree','--write-tree',$left,$right);
    die "Candidates conflict at their integration boundary\n" unless TelosObligations::object_id($tree);
    return git('commit-tree',$tree,'-p',$left,'-p',$right,'-m','Combine actualization candidates')
        // die "Cannot record the integration candidate\n";
}
sub merge_into {
    my ($ref,$base,@tips) = @_;
    my $existing = TelosObligations::head($ref);
    return $existing if defined $existing;
    my $combined = $base;
    $combined = merge($combined,$_) for @tips;
    git('update-ref','--no-deref',$ref,$combined,'') // die "Cannot retain $ref\n";
    return $combined;
}
sub start {
    my ($id,$definition,$refs,$revision,$shadow) = @_;
    my $file = TelosInterview::refs_file($refs);
    return one('workflow','instance','start','--id',$id,'--definition',$definition,'--revision',($revision // 1),
        '--refs-file',$file->filename,Authorization::binding_args($shadow));
}
sub transition {
    my ($i,$edge,$refs) = @_;
    my $file = TelosInterview::refs_file($refs);
    one('workflow','transition','apply','--id',$i->{id},'--expected',$i->{sequence},
        '--operation-id',identifier($i->{id},$i->{sequence},$edge),'--name',$edge,'--refs-file',$file->filename);
    return {instance=>$i->{id},event=>$edge};
}
sub all_refs {
    my ($i,$history) = @_;
    $history //= [call('workflow','transition','history','--id',$i->{id})];
    my %refs=%{$i->{refs}};
    for my $edge (@$history) {
        delete @refs{qw(reason failure)} if $edge->{name} eq 'resume_delivery';
        @refs{keys %{$edge->{refs}}} = values %{$edge->{refs}};
    }
    return \%refs;
}
sub work {
    my ($refs,$id,$instructions,$criteria) = @_;
    my ($instruction_file,$criteria_file) = (File::Temp->new,File::Temp->new);
    print {$instruction_file} encode_utf8($instructions) or die $!;
    print {$criteria_file} encode_utf8($criteria) or die $!;
    $instruction_file->flush or die $!;
    $criteria_file->flush or die $!;
    return one('telos','work','create','--id',$id,'--spec-id',$refs->{spec_id},'--spec-revision',$refs->{spec_revision},
        '--instructions-file',$instruction_file->filename,'--criteria-file',$criteria_file->filename)->{ref};
}

sub policy {
    my ($i) = @_;
    my $definition = $i->{definition};
    return unless ($i->{revision} == 1 && ($definition eq $parent || $definition eq $child))
        || ($definition eq $child && $i->{revision} == 2);
    my $r = $i->{refs};
    my $providers = recorded_providers($r);
    my %checked;
    for my $stage (@provider_stages) {
        my $name = $providers->{$stage};
        die "Invalid recorded actualization provider for $stage\n"
            unless defined($name) && !ref($name) && ($checked{$name} ||= ProviderAdapter::available($name));
    }
    my $legacy = { %$i, revision=>1, definition=>$TelosDelivery::definition,
        id=>$definition eq $child ? $i->{id} : 'implementation-' . identifier($i->{id},'combined-policy') };
    my $config = TelosDelivery::policy($legacy);
    $config->{definition} = $definition;
    delete $config->{states}{defining_work};
    $config->{states}{implementing}{provider} = $providers->{implementation};
    $config->{states}{testing}{provider} = $providers->{testing};
    $config->{states}{reviewing}{provider} = $providers->{review};
    $config->{states}{implementing}{prompt} .=
        ' Leave the changes for Servitor to checkpoint. The controller owns publication to the delivery branch.';
    my $prepublication = ' Evaluate the pinned candidate before publication. The delivery branch still points to its previous commit at this stage. For a criterion phrased about the delivered commit, verify the candidate itself. The controller checks and advances the destination ref after verification and review.';
    for my $state (qw(testing reviewing)) {
        $config->{states}{$state}{prompt} .= $prepublication;
    }
    if ($definition eq $child) {
        if ($r->{mode} eq 'verify') {
            if ($i->{revision} == 2) {
                my $states = ProjectWorkflows::artifact('builtin:telos-planned-work-v2')->{policy}{states};
                $config->{states}{$_} = $states->{$_} for qw(test_decision review_decision);
                $config->{states}{implementing}{prompt} = $states->{implementing}{prompt};
            }
            $config->{states}{testing}{outcomes}{failed}='verification_failed';
            $config->{states}{reviewing}{outcomes}{rejected}='verification_rejected';
        }
        return $config;
    }
    die "Invalid recorded delivery target\n" unless parse_ref($r->{target});
    delete $config->{states}{implementing};
    $config->{states}{integrating}{publish_ref}=$r->{target};
    $config->{states}{testing}{prompt}.=' Validate the combined candidate against all criteria carried in this Work. On success return refs.report as a JSON-encoded string with version 1 and an observations array. Each observation has obligations (one or more exact IDs assigned to items in refs.manifest from refs.gaps), outcome (pass, fail or inconclusive), and detail (the concrete check, commands and observed results). Cover every assigned criterion against refs.candidate. Omit unassigned dispositions. Use failed for any failure or inconclusive check.';
    my $prompt = <<'PROMPT';
Inspect the tracked source at refs.base_commit and the admitted specification at refs.spec. Read refs.gaps as an array of obligation records and refs.active_work as existing Work.
Return outcome ok and refs.plan as a JSON-encoded string. The decoded object must use this shape:
{"version":1,"items":[{"id":"implementation","mode":"implement","instructions":"One work description","criteria":"One acceptance description","priority":0,"obligations":["example-id"],"requires":[],"resources":[]}],"dispositions":[]}
Replace example-id with the exact string from a gap record's obligation field. All list fields in the example are required, even when empty. Use short ASCII tokens for IDs and resources, a single string for each of instructions and criteria, and an integer priority from -999999 through 999999. Each item must list at least one valid gap ID. List actual predecessor item IDs in requires.
Keep coupled requirements together and decompose only truly independent outcomes. Mode is implement or verify. Use verify when the source may already satisfy the criterion and evidence is needed.
Write Work criteria so they can be checked against a candidate before publication. If the agreed wording refers to the delivered commit, make its prepublication check about the exact candidate. The delivery branch advancing to that candidate is a controller publication check, so do not ask an executor to move the target ref or require it to point at a candidate during testing or review.
Account for each gap not covered by an item with a disposition containing obligation (the exact gap ID), kind (covered, blocked, or no_change), and reason. A covered disposition also requires work (the pinned ref of eligible open Work). Do not edit the checkout or launch executors.
PROMPT
    $config->{states}{planning} = {provider=>$providers->{planning},recovery=>{read_only=>JSON::PP::true},tags=>['prioritizer'],outcomes=>{ok=>'propose',executor_error=>'execution_failed'},
        prompt=>$prompt};
    return $config;
}

sub manifest {
    my ($i,$r,$work) = @_;
    my $plan = read_json($r->{plan});
    die "Expected planning result version 1\n" unless ref($plan) eq 'HASH' && defined($plan->{version})
        && $plan->{version} eq '1' && ref($plan->{items}) eq 'ARRAY'
        && ref($plan->{dispositions}) eq 'ARRAY' && @{$plan->{items}} <= 32;
    my %gap = map { $_->{obligation}=>$_ } @{read_json($r->{gaps})};
    my $items = WorkflowComposition::plan($plan->{items},sub {
        return 'implementation-' . identifier($i->{id},$_[0],'instance');
    });
    my %covered;
    for my $p (@$items) {
        my $id = $p->{id};
        die "Invalid mode for plan item $id\n" unless ($p->{mode} // '') =~ /\A(?:implement|verify)\z/;
        die "Plan item $id requires instructions and criteria as text\n"
            unless TelosObligations::text($p->{instructions}) && TelosObligations::text($p->{criteria});
        die "Plan item $id must list exact obligation IDs from the gap snapshot\n"
            unless ref($p->{obligations}) eq 'ARRAY' && @{$p->{obligations}}
            && !grep { !TelosObligations::token($_) || !$gap{$_} } @{$p->{obligations}};
        $p->{work_id} = identifier($i->{id},$id,'work');
        $covered{$_}=1 for @{$p->{obligations}};
    }
    for my $d (@{$plan->{dispositions}}) {
        die "Invalid planning disposition\n" unless ref($d) eq 'HASH' && TelosObligations::token($d->{obligation})
            && $gap{$d->{obligation}} && !$covered{$d->{obligation}} && TelosObligations::text($d->{reason})
            && ($d->{kind} // '') =~ /\A(?:covered|blocked|no_change)\z/;
        if ($d->{kind} eq 'covered') {
            my $ref = $d->{work} // '';
            die "Coverage must refer to existing open Work for this spec revision\n"
                unless grep { $_->{ref} eq $ref && $_->{state} eq 'open' && $_->{spec_revision} == $r->{spec_revision} } @$work;
        }
        $covered{$d->{obligation}}=1;
    }
    die "Planning result omitted an obligation\n" if grep { !$covered{$_} } keys %gap;
    return {items=>$items,dispositions=>$plan->{dispositions}};
}

sub is_terminal { WorkflowStatus::terminal($_[0]) }
sub integrated { is_terminal($_[0]) && $_[0]{state} eq 'done' }

sub snapshot_gaps {
    my ($cfg,$spec,$source) = @_;
    return [grep { $_->{status} ne 'satisfied' }
        @{TelosObligations::projection($cfg->{spec_id},$spec->{revision},$source)}];
}

sub batch_id { return 'actualization-' . identifier('approved-delivery',$_[0]); }
sub retry_id { return 'actualization-' . identifier('retry-planning',$_[0]); }

sub open_work {
    my ($spec_id,$instances) = @_;
    my %final_work = map { $_->{refs}{work} => 1 }
        grep { is_child($_) && is_terminal($_) } @$instances;
    return grep { !$final_work{$_->{ref}} } call('telos','work','list','--spec-id',$spec_id,'--state','open');
}

sub work_snapshot {
    return refs_json([map {
        {ref=>$_->{ref},spec_revision=>$_->{spec_revision},instructions=>$_->{instructions},criteria=>$_->{criteria}}
    } @_]);
}

sub latest_batch {
    my ($id,$instances) = @_;
    my $batch = $instances->{batch_id($id)};
    ($batch) = grep { is_parent($_) && ($_->{refs}{admission}//'') eq $id && !$_->{refs}{retry_of} }
        values %$instances unless $batch;
    return unless $batch;
    while (my $next = $instances->{retry_id($batch->{id})}) {
        $batch = $next;
    }
    return $batch;
}

sub planning_retryable {
    my ($instance,$last) = @_;
    return is_parent($instance) && $last
        && (($instance->{state} eq 'blocked' && $last->{source} eq 'planning' && $last->{name} eq 'execution_failed')
            || ($instance->{state} eq 'rejected' && $last->{source} eq 'admitting' && $last->{name} eq 'reject'));
}

sub retry_conflict {
    my ($reason) = @_;
    if ($ENV{SERVITOR_API_ERRORS}) {
        print STDERR "$reason\n";
        exit 67;
    }
    die "$reason\n";
}

sub retry_planning {
    my ($id) = @_;
    my @instances = call('workflow','instance','list');
    my %instance = map { $_->{id}=>$_ } @instances;
    my $old = $instance{$id};
    unless ($old && is_parent($old)) {
        exit 44 if $ENV{SERVITOR_API_ERRORS};
        die "Unknown actualization batch\n";
    }
    my $retry = retry_id($id);
    return {instance=>$retry,retry_of=>$id} if $instance{$retry};
    my $last = [call('workflow','transition','history','--id',$id)]->[-1];
    retry_conflict("Only a failed or rejected planning attempt can be retried") unless planning_retryable($old,$last);
    my $r = $old->{refs};
    my $cfg = configuration();
    retry_conflict("Project no longer authorizes this delivery") unless authorized_policy($cfg,$r);
    my $spec = one('telos','spec','show','--id',$r->{spec_id});
    retry_conflict("The specification or delivery source changed. Inspect the current delivery before retrying.")
        unless $spec->{revision} == $r->{spec_revision}
            && (TelosObligations::head($r->{target}) // '') eq $r->{base_commit};
    my $pending = snapshot_gaps({spec_id=>$r->{spec_id}},$spec,$r->{base_commit});
    retry_conflict("Obligation evidence changed. Inspect current delivery before retrying.")
        unless TelosObligations::digest($pending) eq TelosObligations::digest(read_json($r->{gaps}));
    retry_conflict("A delivery is already active for this target") if grep {
        is_parent($_) && $_->{refs}{target} eq $r->{target} && !is_terminal($_)
    } @instances;
    my $active = work_snapshot(open_work($r->{spec_id},\@instances));
    if ($r->{delivery_role}) {
        my $policy = ProjectWorkflows::pinned_policy($id) // die "Missing pinned delivery policy\n";
        ProjectWorkflows::pin_policy($retry,$policy);
    }
    start($retry,$old->{definition},{%$r,retry_of=>$id,active_work=>$active},undef,Authorization::binding_id($old));
    return {instance=>$retry,retry_of=>$id};
}

sub reserved {
    my ($instance) = @_;
    return one('workflow','transition','reservation','--id',$instance->{id},'--expected',$instance->{sequence});
}

sub rejection_reason {
    my ($cfg,$a) = @_;
    return 'Superseded by a newer specification revision' if $a->{current_revision} != $a->{revision};
    return 'Delivery authorization changed' unless $cfg && $cfg->{mode} && $cfg->{target} eq $a->{target};
    return;
}

sub batch_reason {
    my ($refs) = @_;
    return $refs->{reason} // $refs->{findings} // $refs->{report}
        // ($refs->{failure} ? "Executor failed: $refs->{failure}" : undef);
}

sub terminal_reason {
    my ($i,$refs) = @_;
    my $reason = batch_reason($refs);
    if (!$reason && $i->{state} eq 'observed') {
        $reason = join '; ', map { "$_->{obligation}: $_->{reason}" } @{read_json($refs->{manifest})->{dispositions}};
    }
    return $reason || $i->{state};
}

sub delivery_status {
    my ($a,$instances) = @_;
    return unless $a;
    my $status = {map { $_=>$a->{$_} } qw(id spec_id revision target state source reason)};
    $instances //= {map { $_->{id}=>$_ } call('workflow','instance','list')};
    my $i = latest_batch($a->{id},$instances);
    $status->{instance} = $i->{id} if $i;
    return $status if $a->{state} ne 'queued'
        && !($a->{state} eq 'blocked' && $i && $i->{refs}{retry_of} && !is_terminal($i));
    my $cfg = eval { configuration() };
    my $reason = $@ || rejection_reason($cfg,$a);
    if ($i) {
        $status->{instance} = $i->{id};
        my %stage = (planning=>'planning',admitting=>'planning',materializing=>'planning',
            executing=>'implementing',repair_pending=>'verifying',repairing=>'implementing',testing=>'verifying',reviewing=>'verifying',integrating=>'verifying',done=>'verifying');
        $status->{state} = $stage{$i->{state}} // 'blocked';
        $reason //= terminal_reason($i,all_refs($i)) if $status->{state} eq 'blocked';
        my ($action) = grep { $_->{sequence} == $i->{sequence} && defined $_->{blocker} }
            call('servitor','action','list','--instance',$i->{id});
        $reason //= $action->{blocker} if $action;
    } elsif (!$reason && !TelosObligations::head($a->{target})) {
        $reason = 'Delivery branch does not exist';
    }
    if ($reason) {
        chomp $reason;
        @$status{qw(state reason)} = ('blocked',$reason);
    }
    return $status;
}

# The admission transition owns the assignment, even if a later executor
# has supplied a reference with the same name.
sub assigned_obligations {
    my ($history) = @_;
    my ($admission) = grep { $_->{source} eq 'admitting' && $_->{destination} eq 'materializing' } @$history;
    return unless $admission;
    my $m = read_json($admission->{refs}{manifest});
    return {map { $_=>1 } map { @{$_->{obligations}} } @{$m->{items}}};
}

sub prepare_repair {
    my ($i,$target) = @_;
    my $initial = $i->{refs};
    my $decline = sub { transition($i,'decline_repair',{reason=>$_[0]}) };
    return $decline->('Repair authority unavailable') unless $initial->{repair_digest} && authorized($initial,$i);
    return $decline->('Delivery target moved before repair') if $target ne $initial->{base_commit};
    my $history = [call('workflow','transition','history','--id',$i->{id})];
    return $decline->('Repair budget exhausted after one attempt')
        if grep { $_->{name} eq 'start_repair' } @$history;
    my ($assembly) = grep { $_->{name} eq 'assembled' } @$history;
    my $failure = $history->[-1];
    my $candidate = $failure->{refs}{candidate};
    return $decline->('Failure does not match the assembled candidate')
        unless $assembly && $failure->{name} eq 'report_defect'
            && $assembly->{refs}{candidate} eq $candidate;
    my $assigned = assigned_obligations($history) or return $decline->('Missing repair manifest');
    my $checks = ObligationEvidence::counterexamples($failure->{refs}{report},$assigned)
        or return $decline->('Verification did not supply a reproducible counterexample');
    my $criteria = join "\n",map { "- $_->{criterion}" } @{read_json($initial->{gaps})};
    my $work = work($initial,identifier($i->{id},'combined-repair'),
        "Repair the combined candidate $candidate within the approved criteria. Reproduce the reported counterexamples and add regression coverage.",
        $criteria);
    return transition($i,'start_repair',{work=>$work,base_commit=>$candidate,
        failed_candidate=>$candidate,counterexamples=>refs_json($checks)});
}

sub replacement_objection {
    my ($failed,$candidate) = @_;
    return 'Repair did not retain the failed candidate history'
        unless TelosObligations::object_id($failed) && TelosObligations::object_id($candidate)
            && defined git('merge-base','--is-ancestor',$failed,$candidate);
    my $before = git('rev-parse','--verify',"$failed^{tree}");
    my $after = git('rev-parse','--verify',"$candidate^{tree}");
    return 'Cannot verify repair trees' unless defined $before && defined $after;
    return 'Repair did not change the failed tree' if $before eq $after;
    return;
}

sub publication_check {
    my ($instance,$intent) = @_;
    return {} unless is_parent($instance);
    my $history = [call('workflow','transition','history','--id',$instance->{id})];
    my $assigned = assigned_obligations($history) or return {reason=>'Missing combined verification manifest'};
    my ($repair) = grep { $_->{name} eq 'start_repair' } @$history;
    if ($repair) {
        return {reason=>'Repair authorization expired before publication'}
            unless $instance->{refs}{repair_digest} && authorized($instance->{refs},$instance);
        my $failed = $repair->{refs}{failed_candidate};
        my $candidate = $intent->{candidate};
        my ($submission) = grep { $_->{source} eq 'repairing' && $_->{name} eq 'submit_candidate' } @$history;
        return {reason=>'Repair does not match submitted candidate'}
            unless $submission && $submission->{refs}{candidate} eq $candidate;
        my $objection = replacement_objection($failed,$candidate);
        return {reason=>$objection} if defined $objection;
        my $reason = ObligationEvidence::regression_objection($intent->{verification},$assigned,
            read_json($repair->{refs}{counterexamples}));
        return {reason=>$reason} if defined $reason;
    }
    my ($prior) = grep { $_->{name} eq 'recheck_dispute' } @$history;
    # A recheck can confirm the original defect. Only an authorized repair
    # can replace that candidate, and the original dispute still needs a pass.
    my $original = $repair ? $repair->{refs}{failed_candidate} : $intent->{candidate};
    return {reason=>'Disputed candidate changed'} if $prior && $prior->{refs}{candidate} ne $original;
    my $disputed = $prior ? read_json($prior->{refs}{disputed_obligations}) : [];
    my $check = ObligationEvidence::publication_check($intent->{verification},$assigned,$disputed);
    if (!$repair && !$prior && $check->{failed} && $instance->{refs}{admission}) {
        $check->{recheck} = {candidate=>$intent->{candidate},disputed_report=>$intent->{verification},
            disputed_obligations=>refs_json($check->{failed})};
    }
    return $check;
}

# Only workflows that declare the return edge opt in. Check after releasing
# the publication reservation so the visit can transition again.
sub recheck_dispute {
    my ($instance,$refs) = @_;
    return unless grep { $_->{name} eq 'recheck_dispute' }
        call('workflow','transition','list','--id',$instance->{id});
    return transition($instance,'recheck_dispute',$refs);
}

sub assess_delivered {
    my ($i,$history,$source) = @_;
    my $r = $i->{refs};
    my $assigned = assigned_obligations($history) or return;
    my $assessments = ObligationEvidence::assessments($history,$source,$assigned);
    return unless keys %$assessments;
    my %satisfied = map { $_->{obligation}=>1 } grep { $_->{status} eq 'satisfied' }
        @{TelosObligations::projection($r->{spec_id},$r->{spec_revision},$source)};
    for my $obligation (@{read_json($r->{gaps})}) {
        my $id = $obligation->{obligation};
        next if $satisfied{$id};
        my $assessment = $assessments->{$id} or next;
        my $op = identifier($i->{id},$id,'assessment');
        next if TelosObligations::has_assessment($op);
        TelosObligations::assess($obligation,$source,$assessment->{status},refs_json($assessment->{evidence}),$op);
        return {instance=>$i->{id},event=>'obligation_assessed',obligation=>$id};
    }
    return;
}

sub terminal_admission {
    my ($i,$a) = @_;
    my $history = [call('workflow','transition','history','--id',$i->{id})];
    my $r = all_refs($i,$history);
    if ($i->{state} eq 'done') {
        my $commit = $r->{integrated_commit} // die "Missing durable integration receipt\n";
        my $receipt = assess_delivered($i,$history,$commit);
        return $receipt if $receipt;
        my $remains = grep { $_->{status} ne 'satisfied' }
            @{TelosObligations::projection($a->{spec_id},$a->{revision},$commit)};
        my $note = $remains ? 'Some obligations remain open. Check the plan dispositions and combined test observations.' : undef;
        return TelosObligations::settle_admission($a->{id},'delivered',$commit,$note);
    }
    my $reason = terminal_reason($i,$r);
    my $state = ($i->{state} eq 'cancelled' && $reason =~ /^Superseded/) ? 'superseded' : 'blocked';
    return TelosObligations::settle_admission($a->{id},$state,undef,$reason);
}

sub prepare_subscription {
    my ($body,$cfg) = @_;
    my $spec = $body->{refs}{spec};
    my $admission = TelosObligations::admission_by_id($body->{refs}{admission});
    die "Delivery subscription requires an approved spec revision\n" unless $admission
        && $spec eq "telos:spec:$admission->{spec_id}:$admission->{revision}";
    my @instances = call('workflow','instance','list');
    my %instance = map { $_->{id}=>$_ } @instances;
    if (my $old = latest_batch($admission->{id},\%instance)) {
        die "Conflicting delivery attribution\n" unless
            (Authorization::binding_id($old)//'') eq (Authorization::binding_id($body)//'');
        return {existing=>$old->{id}};
    }
    return {skip=>1} if $admission->{state} ne 'queued';
    my $op = $body->{subscription}{prepare};
    my $selected = $cfg && $cfg->{target} eq $op->{target}
        && ($body->{compatibility} ? !defined($cfg->{selection}) : ($cfg->{selection}//'') eq $body->{selection});
    unless ($selected) {
        return if $body->{compatibility};
        return {skip=>1,receipt=>TelosObligations::settle_admission(
            $admission->{id},'blocked',undef,'Delivery workflow authorization changed before planning')};
    }
    if (my $reason = rejection_reason($cfg,$admission)) {
        return unless $admission->{revision} != $admission->{current_revision};
        return {skip=>1,receipt=>TelosObligations::settle_admission($admission->{id},'superseded',undef,$reason)};
    }
    return if grep { is_parent($_) && $_->{refs}{target} eq $op->{target} && !is_terminal($_) } @instances;
    my $target = TelosObligations::git_commit($op->{target});
    my $gaps = snapshot_gaps($admission,$admission,$target);
    unless (@$gaps) {
        return {skip=>1,receipt=>TelosObligations::settle_admission($admission->{id},'satisfied',$target,undef)};
    }
    if ($body->{compatibility}) {
        my $states = $body->{policy}{states};
        my $work = $body->{policy}{children}{$op->{child}}{states};
        set_legacy_providers($states,$work,$cfg->{providers});
    }
    my $grant = repair_digest($op,$body->{policy}{states});
    return {refs=>{%{$body->{refs}},title=>"Actualize $admission->{title}",spec_id=>$admission->{spec_id},
        spec_revision=>$admission->{revision},base_commit=>$target,target=>$op->{target},parallel=>$op->{parallel},
        ($grant ? (repair_enabled=>'yes',repair_digest=>$grant) : ()),
        delivery_role=>'batch',delivery_child=>$op->{child},
        (defined $cfg->{selection} ? (delivery_selection=>$cfg->{selection}) : provider_refs($cfg->{providers})->%*),
        gaps=>refs_json($gaps),active_work=>work_snapshot(open_work($admission->{spec_id},\@instances))}};
}

sub reconcile_approvals {
    my ($cfg,$instances,$pending,$actions) = @_;
    my %instance = map { $_->{id} => $_ } @$instances;
    for my $a (@$pending) {
        my $i = latest_batch($a->{id},\%instance) or next;
        if ($a->{state} eq 'blocked') {
            return TelosObligations::reopen_admission($a->{id}) if $i->{refs}{retry_of} && !is_terminal($i);
            next;
        }
        return terminal_admission($i,$a) if is_terminal($i);
        my $reason = rejection_reason($cfg,$a);
        $reason //= 'Delivery provider or workflow changed' if $cfg && !authorized_policy($cfg,$i->{refs});
        if (!$reason && ($i->{state} eq 'integrating' || $i->{refs}{repair_digest})) {
            my $tip = TelosObligations::head($a->{target});
            $reason = 'Delivery target moved before publication' unless defined($tip) && $tip eq $i->{refs}{base_commit};
        }
        if ($reason) {
            next if $i->{state} eq 'integrating' && reserved($i);
            return transition($i,'cancel',{reason=>$reason});
        }
        my $receipt = reconcile_spec({%$cfg,spec_id=>$a->{spec_id}},$instances,$a,$actions);
        return $receipt if $receipt;
    }

    for my $a (@$pending) {
        next if $a->{state} ne 'queued' || defined($a->{publication_sequence}) || latest_batch($a->{id},\%instance);
        my $reason = rejection_reason($cfg,$a);
        return TelosObligations::settle_admission($a->{id},'superseded',undef,$reason)
            if $reason && $a->{revision} != $a->{current_revision};
        next if $reason;
        next if grep { is_parent($_) && $_->{refs}{target} eq $a->{target} && !is_terminal($_) } @$instances;
        return reconcile_spec({%$cfg,spec_id=>$a->{spec_id}},$instances,$a,$actions);
    }
    return;
}

sub reconcile {
    my ($cfg,$instances,$pending,$actions) = @_;
    my %instance = map { $_->{id} => $_ } @$instances;
    for my $i (@$instances) {
        next unless is_child($i) && !is_terminal($i);
        my $owner = $instance{$i->{refs}{parent}};
        next if $i->{state} eq 'integrating' && $owner && $owner->{state} eq 'cancelled' && reserved($i);
        return transition($i,'cancel',{reason=>'Owning actualization request was cancelled'})
            if $owner && $owner->{state} eq 'cancelled';
    }
    if (@$pending) {
        my $receipt = reconcile_approvals($cfg,$instances,$pending,$actions);
        return $receipt if $receipt;
    }
    return reconcile_spec($cfg,$instances,undef,$actions) if $cfg && !$cfg->{mode};
    return;
}

sub awaiting_verification_decision {
    my ($state) = @_;
    return $state =~ /\A(?:test_decision|review_decision|preference|fix_permission)\z/;
}

sub active_children {
    my ($instances) = @_;
    my @eligible = grep { is_child($_) && $_->{state} ne 'awaiting_inputs'
        && !awaiting_verification_decision($_->{state}) && !is_terminal($_) } @$instances;
    # A legacy blocked visit can resume, but released its execution resources.
    return grep { $_->{state} ne 'blocked' } @eligible;
}

sub materialize_work {
    my ($i,$r,$admission,$step) = @_;
    my $p = $step->{item};
    my $work_ref = work($r,$p->{work_id},$p->{instructions},$p->{criteria});
    my $definition = $child;
    my %binding;
    if ($i->{refs}{delivery_role}) {
        my $policy = ProjectWorkflows::pinned_policy($i->{id});
        my $child_policy = $policy->{children}{$i->{refs}{delivery_child}} // die "Missing pinned child policy\n";
        $definition = $child_policy->{definition};
        ProjectWorkflows::pin_policy($p->{instance},$child_policy);
        %binding = (delivery_role=>'work',
            (defined $i->{refs}{delivery_selection} ? (delivery_selection=>$i->{refs}{delivery_selection})
                : provider_refs(recorded_providers($i->{refs}))->%*));
    } else {
        %binding = %{provider_refs(recorded_providers($i->{refs}))};
    }
    start($p->{instance},$definition,{
        title=>$p->{id}, parent=>$i->{id}, work=>$work_ref, spec=>$r->{spec},
        spec_id=>$r->{spec_id},target=>$r->{target},
        ($admission ? (admission=>$admission->{id},spec_revision=>$r->{spec_revision}) : ()),
        %binding,
        mode=>$p->{mode}, delivery_branch=>TelosDelivery::target($p->{instance}),
        resources=>refs_json($p->{resources}), obligations=>refs_json($p->{obligations}),
        dependencies=>refs_json($step->{dependencies}),
    },$i->{refs}{delivery_role} ? 1 : ($i->{refs}{child_revision} // 1),Authorization::binding_id($i));
    return {instance=>$p->{instance},event=>'work_materialized'};
}

sub dispatch_work {
    my ($pending,$p,$r,$inputs) = @_;
    # An operator response queues the same Work for fresh admission.
    # Only the incoming edge can authorize writes for a verify item.
    if ($p->{mode} eq 'verify' && $pending->{sequence}) {
        my $last = [call('workflow','transition','history','--id',$pending->{id})]->[-1];
        if ($last && awaiting_verification_decision($last->{source})) {
            my $candidate = $last->{refs}{candidate} // die "Missing decision candidate\n";
            return transition($pending,'start_work',{base_commit=>$candidate})
                if $last->{name} eq 'authorize_fix';
            return transition($pending,'verify_source',{base_commit=>$candidate,candidate=>$candidate})
                if $last->{name} eq 'recheck';
            die "Unknown verification decision\n";
        }
    }
    my @tips = map { all_refs($_)->{integrated_commit} // die "Missing prerequisite integration receipt\n" } @$inputs;
    my $branch = TelosDelivery::target($p->{instance});
    my $base = eval { merge_into($branch,$r->{base_commit},@tips) };
    return transition($pending,'cancel',{reason=>$@ || 'Cannot prepare prerequisite inputs'}) unless $base;
    return $p->{mode} eq 'verify'
        ? transition($pending,'verify_source',{base_commit=>$base,candidate=>$base})
        : transition($pending,'start_work',{base_commit=>$base});
}

sub child_status {
    my ($visit) = @_;
    return 'succeeded' if integrated($visit);
    return $visit->{state} eq 'cancelled' ? 'cancelled' : 'failed' if is_terminal($visit);
    return $visit->{state} eq 'awaiting_inputs' ? 'pending' : 'active';
}

sub reconcile_spec {
    my ($cfg,$instances,$admission,$actions) = @_;
    my %instance = map { $_->{id} => $_ } @$instances;
    my @parents = grep { is_parent($_) && $_->{refs}{spec_id} eq $cfg->{spec_id}
        && $_->{refs}{target} eq $cfg->{target}
        && ($admission ? ($_->{refs}{admission} // '') eq $admission->{id} : !$_->{refs}{admission}) } @$instances;
    my $target = TelosObligations::git_commit($cfg->{target});
    my $spec = $admission // one('telos','spec','show','--id',$cfg->{spec_id});
    my $gaps = snapshot_gaps($cfg,$spec,$target);
    my @work = open_work($cfg->{spec_id},$instances);

    # Only receipts at the present target can support an assessment. Read
    # their full histories again before interpreting the evidence.
    my @done = grep { integrated($_) } @parents;
    my $heads = WorkflowStore::visit_heads([map { $_->{id} } @done],'integrated_commit');
    for my $i (@done) {
        next unless ($heads->{$i->{id}}{value} // '') eq $target;
        my $history = [call('workflow','transition','history','--id',$i->{id})];
        next unless ($history->[-1]{refs}{integrated_commit} // '') eq $target;
        my $receipt = assess_delivered($i,$history,$target);
        return $receipt if $receipt;
    }

    for my $i (@parents) {
        my $state = $i->{state};
        return prepare_repair($i,$target) if $state eq 'repair_pending';
        next unless $state eq 'admitting' || $state eq 'materializing' || $state eq 'executing';
        my $r = all_refs($i);
        if ($state eq 'admitting') {
            my $same = $target eq $r->{base_commit} && $spec->{revision} == $r->{spec_revision}
                && TelosObligations::digest($gaps) eq TelosObligations::digest(read_json($r->{gaps}));
            return transition($i,'reject',{reason=>'Spec, target, or gap evidence changed during planning'}) unless $same;
            my $m = eval { manifest($i,$r,\@work) };
            return transition($i,'reject',{reason=>$@ || 'Plan was invalid'}) unless $m;
            return transition($i,'admit',{manifest=>refs_json($m)});
        }
        my $m = read_json($r->{manifest});
        my $items = $m->{items};
        my %observed;
        for my $item (@$items) {
            my $visit = $instance{$item->{instance}} or next;
            die "Child instance belongs to a different batch\n"
                unless is_child($visit) && ($visit->{refs}{parent} // '') eq $i->{id};
            $observed{$visit->{id}} = child_status($visit);
        }
        if ($state eq 'materializing') {
            my $step = WorkflowComposition::materialize($items,\%observed);
            return transition($i,'activate',{}) if $step->{kind} eq 'activate';
            return materialize_work($i,$r,$admission,$step);
        }
        my $snapshot = DeliveryAdmission::snapshot([active_children($instances)],$actions);
        my $step = WorkflowComposition::decide($items,\%observed,$snapshot,$r->{parallel});
        my $kind = $step->{kind};
        next if $kind eq 'wait';
        return transition($i,'observe',{}) if $kind eq 'empty';
        if ($kind eq 'cancel' || $kind eq 'dispatch') {
            my $p = $step->{item};
            my $pending = $instance{$p->{instance}};
            return transition($pending,'cancel',{reason=>'A required predecessor did not integrate'})
                if $kind eq 'cancel';
            return dispatch_work($pending,$p,$r,[@instance{@{$step->{inputs}}}]);
        }
        my @children = @instance{@{$step->{children}}};
        if ($kind eq 'failed') {
            my $reason = 'At least one Work item did not integrate';
            $reason .= ': ' . join('; ',map {
                "$_->{refs}{title}: " . (batch_reason(all_refs($_)) // $_->{state})
            } @children) if $admission;
            return transition($i,'block',{reason=>$reason});
        }
        die "Unknown composition operation $kind\n" unless $kind eq 'join';
        return transition($i,'block',{reason=>'Delivery target moved during implementation'})
            if $target ne $r->{base_commit};
        my @tips = map { all_refs($_)->{integrated_commit} // die "Missing integration receipt\n" } @children;
        my $candidate = eval { merge_into("refs/heads/servitor/actualization/$i->{id}",$target,@tips) };
        return transition($i,'block',{reason=>$@ || 'Cannot combine implementation candidates'}) unless $candidate;
        my $work_ref;
        if (@children == 1) {
            $work_ref = $children[0]{refs}{work};
        } else {
            my $criteria = join "\n",map { "- $_->{criterion}" } @{read_json($r->{gaps})};
            $work_ref = work($r,identifier($i->{id},'combined-verification'),
                'Verify the integrated tree containing the completed Work. Do not edit the candidate.',$criteria);
        }
        return transition($i,'assembled',{candidate=>$candidate,base_commit=>$candidate,work=>$work_ref});
    }

    return if grep { !is_terminal($_) } @parents;
    unless (@$gaps) {
        return TelosObligations::settle_admission($admission->{id},'satisfied',$target,undef) if $admission;
        return;
    }
    my $key = identifier($cfg->{spec_id},$spec->{revision},$cfg->{target},$target,$gaps);
    my $id = $admission ? batch_id($admission->{id}) : "actualization-$key";
    return if $instance{$id};
    for my $definition ($parent,$child) {
        TelosInterview::install_definition($definition,1,"$root/workflows/$definition-v1.json");
    }
    # Keep previously published v1 definitions and in-flight batches pinned.
    my $work_definition = ProjectWorkflows::artifact('builtin:telos-planned-work-v2')->{definition};
    my $file = TelosInterview::refs_file($work_definition);
    TelosInterview::install_definition($child,2,$file->filename);
    start($id,$parent,{
        child_revision=>2,
        title=>"Actualize $spec->{title}", spec=>"telos:spec:$cfg->{spec_id}:$spec->{revision}",
        spec_id=>$cfg->{spec_id},spec_revision=>$spec->{revision},base_commit=>$target,
        target=>$cfg->{target},%{provider_refs($cfg->{providers})},parallel=>$cfg->{parallel},
        ($admission ? (admission=>$admission->{id}) : ()),
        gaps=>refs_json($gaps),active_work=>work_snapshot(@work),
    });
    return {instance=>$id,event=>'planning_requested'};
}
1;
