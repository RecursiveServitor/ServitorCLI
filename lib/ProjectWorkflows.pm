package ProjectWorkflows;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Spec;
use JSON::PP;
use ProjectScope ();
use WorkflowStore ();
use ProjectSpecification ();
use TelosAuthority ();
use TelosContracts ();
use ExecutorProfiles ();
use Authorization ();
use Runs ();
use RoleBinding ();
use ServitorRunner ();
use StateDB ();
use SubscriptionSources ();
use TelosInterview ();
use TelosObligations ();
use TelosWork ();

my $json = JSON::PP->new->canonical->utf8;
my $db = "$Runs::dir/servitor.sqlite3";
my %composer_field = map { $_=>1 } qw(text title spec.ref spec.id spec.revision spec.body spec.obligations spec.authority spec.contracts spec.focus
    project.id project.draft_id project.delivery_target project.interpreter_provider);
sub quote { TelosObligations::quote($_[0]) }
sub project { quote(ProjectScope::key()) }
sub payload { quote($json->encode($_[0])) }

my %preparers = (
    'telos.delivery' => {
        validate => sub { require Actualization; Actualization::validate_subscription(@_) },
        prepare => sub { require Actualization; Actualization::prepare_subscription($_[0],Actualization::configuration()) },
        started => 'planning_requested',
    },
);

sub read_artifact {
    my ($source,$root) = @_;
    $root //= Runs::project();
    my $path;
    if ($source =~ /\Abuiltin:([a-z0-9][a-z0-9-]*)\z/) {
        $path = "$TelosInterview::root/workflows/$1.json";
    } else {
        die "Workflow path must be relative to the project\n"
            if File::Spec->file_name_is_absolute($source) || $source =~ m{(?:^|/)\.\.(?:/|$)};
        $path = "$root/$source";
    }
    my $body = ServitorRunner::read_record($path);
    die "Invalid workflow artifact for '$source'\n" unless ref($body) eq 'HASH';
    if ($source =~ m{\A\.servitor/installed/([a-f0-9]{64})\.json\z}) {
        die "Installed workflow content changed\n" unless $1 eq sha256_hex($json->encode($body));
    }
    return $body;
}

sub checks {
    my ($registry,$selection) = @_;
    my $grant = ($registry->{installation}//{})->{$selection} // {};
    return $grant->{checks} // {};
}

sub bindings {
    my ($registry,$selection) = @_;
    return (checks($registry,$selection),$registry->{verification},$registry->{read_only});
}

sub artifact {
    my ($source,$root,$checks,$verification,$read_only) = @_;
    $root //= Runs::project();
    return normalize_artifact(read_artifact($source,$root),$root,$source,$checks,$verification,$read_only);
}

sub normalize_artifact {
    my ($artifact,$root,$name,$checks,$verification,$read_only) = @_;
    die "Invalid workflow artifact for '$name'\n" unless ref($artifact) eq 'HASH'
        && ($artifact->{version}//0) eq '1' && TelosObligations::token($artifact->{id})
        && ref($artifact->{definition}) eq 'HASH' && ref($artifact->{policy}) eq 'HASH'
        && ref($artifact->{policy}{states}) eq 'HASH'
        && ref($artifact->{children} // {}) eq 'HASH'
        && ref($artifact->{triggers} // []) eq 'ARRAY'
        && ref($artifact->{subscriptions} // []) eq 'ARRAY';
    die "Invalid project_specification setting for '$name'\n"
        if exists $artifact->{project_specification} && !JSON::PP::is_bool($artifact->{project_specification});
    if (exists $artifact->{decision_entries}) {
        my $entries = $artifact->{decision_entries};
        die "Expected named decision entries for '$name'\n" unless ref($entries) eq 'HASH';
        my %states = map { $_=>1 } @{$artifact->{definition}{states}};
        delete @states{@{$artifact->{definition}{terminal} // []}};
        for my $entry (keys %$entries) {
            WorkflowStore::name($entry);
            my $state = WorkflowStore::name($entries->{$entry});
            my $stage = $artifact->{policy}{states}{$state};
            die "Entry '$entry' must name a nonterminal decision in '$name'\n"
                unless $states{$state} && ref($stage) eq 'HASH' && keys(%$stage)==1
                    && ref($stage->{decision}) eq 'HASH'
                    && !exists $stage->{decision}{delivery_review};
        }
    }
    my %trigger;
    for my $t (@{$artifact->{triggers} // []}) {
        die "Invalid composer trigger for '$name'\n" unless ref($t) eq 'HASH'
            && TelosObligations::token($t->{id}) && !$trigger{$t->{id}}++
            && ($t->{event}//'') eq 'composer.submitted' && ($t->{version}//0) eq '1'
            && TelosObligations::text($t->{label}) && TelosObligations::text($t->{prompt})
            && ref($t->{attachments} // []) eq 'ARRAY' && @{$t->{attachments} // []} <= 1
            && ref($t->{inputs}) eq 'HASH';
        my $spec = @{$t->{attachments} // []};
        die "Invalid composer attachment for '$name'\n" if $spec && ($t->{attachments}[0] // '') ne 'spec';
        die "Invalid composer input for '$name'\n" if grep {
            !defined || ref || !$composer_field{$_} || (!$spec && /^spec\./)
        } values %{$t->{inputs}};
        die "Contract focus requires project_specification for '$name'\n"
            if !$artifact->{project_specification} && grep { $_ eq 'spec.focus' } values %{$t->{inputs}};
        die "Composer trigger for '$name' must bind text to a valid input\n"
            unless (grep { $_ eq 'text' } values %{$t->{inputs}})
                && !(grep { !TelosObligations::token($_) } keys %{$t->{inputs}});
    }
    $artifact->{policy}{definition} = $artifact->{id};
    for my $visit (sort keys %{$artifact->{policy}{states}}) {
        my $stage = $artifact->{policy}{states}{$visit};
        die "Invalid workflow stage for '$name'\n" unless ref($stage) eq 'HASH';
        # Keep the Project ceiling separate from an explicit stage deadline.
        # Workspace ownership is known only when binding the actual visit.
        delete $stage->{project_attempt_timeout_seconds};
        delete $stage->{project_timeout_retries};
        delete $stage->{project_timeout_repeat_edge};
        if ($verification && $stage->{delivery_check}) {
            $stage->{project_attempt_timeout_seconds} = $verification->{attempt_timeout_seconds};
            $stage->{project_timeout_retries} = $verification->{timeout_retries}
                if exists $verification->{timeout_retries};
            if ($verification->{timeout_retries} && !$stage->{recovery}{verify}) {
                require DeliveryEvidence;
                DeliveryEvidence::pin_timeout_repeat($artifact->{definition},$visit,$stage);
            }
        } elsif ($read_only && ExecutorProfiles::read_only_stage($stage)) {
            $stage->{project_attempt_timeout_seconds} = $read_only->{attempt_timeout_seconds};
        }
        if (exists $stage->{check}) {
            ExecutorProfiles::fields('named check stage',$stage,qw(check outcomes));
            my $key = $stage->{check};
            die "Invalid check name\n" unless ExecutorProfiles::name($key);
            # Defer a missing grant to policy validation. Other workflows'
            # triggers and already pinned visits must still be readable.
            if (ref($checks) eq 'HASH' && exists $checks->{$key}) {
                require WorkflowJob;
                WorkflowJob::validate_command($checks->{$key});
                $stage->{job} = {argv=>[@{$checks->{$key}{argv}}],resource=>'build-test',
                    name=>delete($stage->{check}),source=>'retained'};
            }
        }
        $stage->{executor} = File::Spec->rel2abs($stage->{executor},$root) if defined $stage->{executor};
        if (ref($stage->{effect}) eq 'HASH' && defined $stage->{effect}{adapter}
            && $stage->{effect}{adapter} !~ /\Abuiltin:/) {
            $stage->{effect}{adapter} = File::Spec->rel2abs($stage->{effect}{adapter},$root);
        }
    }
    for my $child (sort keys %{$artifact->{children} // {}}) {
        die "Invalid child selection '$child'\n" unless TelosObligations::token($child);
        normalize_artifact($artifact->{children}{$child},$root,"$name/$child",undef,$verification,$read_only);
    }
    my %subscription;
    for my $sub (@{$artifact->{subscriptions} // []}) {
        die "Invalid subscription for '$name'\n" unless ref($sub) eq 'HASH'
            && TelosObligations::token($sub->{id}) && !$subscription{$sub->{id}}++
            && ref($sub->{require} // []) eq 'ARRAY' && ref($sub->{inputs}) eq 'HASH';
        my $source = SubscriptionSources::source($sub);
        die "Invalid subscription consumer\n" if exists $sub->{consumer}
            && (!TelosObligations::token($sub->{consumer}) || !$source->{read});
        die "Invalid subscription routing\n" if exists $sub->{routing}
            && (!$source->{read} || ($sub->{routing}//'') !~ /\A(?:independent|exclusive)\z/
                || ($sub->{routing} eq 'exclusive' && (!defined($sub->{consumer}) || $sub->{prepare})));
        die "Invalid subscription exclusion\n" if exists $sub->{unless_present}
            && (!$source->{read} || ref($sub->{unless_present}) ne 'ARRAY'
                || grep { !defined || ref || !$source->{fields}{$_} || $source->{derived}{$_} }
                    @{$sub->{unless_present}});
        my $optional = $sub->{optional_inputs} // {};
        die "Invalid optional subscription inputs\n" unless ref($optional) eq 'HASH'
            && !grep { exists $sub->{inputs}{$_} || !TelosObligations::token($_) } keys %$optional;
        die "Unknown event field in subscription '$sub->{id}'\n"
            if grep { !defined || ref || !$source->{fields}{$_} } (@{$sub->{require} // []},values %{$sub->{inputs}},values %$optional);
        die "Invalid subscription input name\n"
            if grep { !TelosObligations::token($_) } keys %{$sub->{inputs}};
        next unless exists $sub->{prepare};
        my $operation = ref($sub->{prepare}) eq 'HASH' && $preparers{$sub->{prepare}{operation}//''};
        die "Unknown subscription preparation operation\n" unless $operation && $source->{preparers}{$sub->{prepare}{operation}};
        $operation->{validate}->($artifact,$sub);
    }
    return $artifact;
}

sub collect_instructions {
    my ($artifact,$names) = @_;
    my $policy = $artifact->{policy};
    RoleBinding::validate($policy->{role_bindings},$names)
        if ref($policy) eq 'HASH' && exists $policy->{role_bindings};
    for my $child (sort keys %{$artifact->{children} // {}}) {
        collect_instructions($artifact->{children}{$child},$names);
    }
}

# Check the entire Project namespace without resolving unrelated executors.
# Use the caller's snapshot for any workflow it has already loaded.
sub validate_instructions {
    my ($workflows,$names) = @_;
    $names //= {};
    for my $name (sort keys %$workflows) {
        my $source = $workflows->{$name};
        collect_instructions(ref($source) ? $source : read_artifact($source),$names);
    }
}

sub configuration {
    my ($names) = @_;
    my $root = Runs::project();
    my $registry = registry();
    $registry->{entry_points} //= {};
    for my $name (sort keys %{$registry->{workflows}}) {
        my $source = $registry->{workflows}{$name};
        die "Invalid selection '$name'\n" unless TelosObligations::token($name) && TelosObligations::text($source);
        $registry->{workflows}{$name} = artifact($source,$root,bindings($registry,$name));
    }
    validate_instructions($registry->{workflows},$names);
    if (exists $registry->{entry_points}{brief}) {
        my $name = $registry->{entry_points}{brief};
        die "Unknown brief workflow selection\n" unless TelosObligations::token($name) && exists $registry->{workflows}{$name};
    }
    return $registry;
}

sub recovery_binding {
    my $selection = registry()->{recovery} // {provider=>'codex'};
    return $selection if exists $selection->{provider};
    return ExecutorProfiles::bind($selection->{executor_profile});
}

sub registry {
    my $root = Runs::project();
    my $file = "$root/.servitor/workflows.json";
    my $registry = -f $file ? ServitorRunner::read_record($file) : {version=>1,workflows=>{}};
    die "Invalid project workflow registry\n" unless ref($registry) eq 'HASH'
        && ($registry->{version}//0) eq '1' && (!exists $registry->{workflows} || ref($registry->{workflows}) eq 'HASH')
        && (!exists $registry->{entry_points} || ref($registry->{entry_points}) eq 'HASH');
    $registry->{workflows} //= {};
    for my $key (qw(verification read_only)) {
        next unless exists $registry->{$key};
        my $rule = $registry->{$key};
        ExecutorProfiles::fields("project $key",$rule,'attempt_timeout_seconds',
            ($key eq 'verification' ? 'timeout_retries' : ()));
        ExecutorProfiles::check_timeout($rule->{attempt_timeout_seconds});
        ExecutorProfiles::check_retries($rule->{timeout_retries}) if exists $rule->{timeout_retries};
    }
    if (exists $registry->{recovery}) {
        my $recovery = $registry->{recovery};
        die "Invalid recovery provider in $file\n" unless ref($recovery) eq 'HASH'
            && keys(%$recovery) == 1
            && (ExecutorProfiles::name($recovery->{executor_profile}) ||
                (defined($recovery->{provider}) && !ref($recovery->{provider})
                    && $recovery->{provider} =~ /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/));
    }
    return $registry;
}

sub delivery_selection {
    my ($registry) = @_;
    my @delivery;
    for my $name (sort keys %{$registry->{workflows}}) {
        my $artifact = $registry->{workflows}{$name};
        push @delivery, {selection=>$name,artifact=>$artifact,subscription=>$_}
            for grep { ref($_->{prepare}) eq 'HASH' && $_->{prepare}{operation} eq 'telos.delivery' }
                @{$artifact->{subscriptions} // []};
    }
    die "Select one workflow with delivery authority per project\n" if @delivery > 1;
    return $delivery[0];
}

sub install_definition {
    my ($id,$definition) = @_;
    my $file = TelosInterview::refs_file($definition);
    TelosInterview::install_definition($id,1,$file->filename);
}

sub configured_policy {
    my ($artifact,$validate,$definitions) = @_;
    my $definition = $artifact->{id} . '-' . substr(sha256_hex($json->encode($artifact->{definition})),0,24);
    if ($definitions) {
        $definitions->{$definition} = $artifact->{definition};
    } else {
        install_definition($definition,$artifact->{definition});
    }
    my $policy = $validate->($definition,$artifact->{policy});
    require ExecutionCapabilities;
    ExecutionCapabilities::annotate($policy,$artifact->{definition});
    for my $name (sort keys %{$artifact->{children} // {}}) {
        my $child = configured_policy($artifact->{children}{$name},$validate,$definitions);
        $policy->{children}{$name} = $child;
    }
    return $policy;
}

sub successor_artifact {
    my ($handoff) = @_;
    my $selection = $handoff->{selection};
    my $registry = registry();
    my $source = $registry->{workflows}{$selection};
    die "Unknown workflow selection '$selection'\n" unless TelosObligations::text($source);
    my $artifact = artifact($source,Runs::project(),bindings($registry,$selection));
    validate_instructions({%{$registry->{workflows}},$selection=>$artifact});
    # Resolve only a destination-declared question. The changed initial state
    # becomes part of the definition digest before any successor can start.
    if (exists $handoff->{decision_entry}) {
        my $entry = $handoff->{decision_entry};
        my $state = $artifact->{decision_entries}{$entry}
            // die "Unknown decision entry '$entry' in '$selection'\n";
        my $decision = $artifact->{policy}{states}{$state}{decision};
        my @required = (@$decision{qw(prompt_ref subject_ref subject_digest_ref preview_ref)},
                        @{$decision->{preview_refs} // []});
        for my $ref (@required) {
            next unless defined $ref;
            die "Decision entry '$entry' requires input '$ref'\n" unless exists $handoff->{inputs}{$ref};
        }
        $artifact->{definition}{initial} = $state;
    }
    my $initial = $artifact->{policy}{states}{$artifact->{definition}{initial}};
    die "Successor '$selection' requires an initial policy stage that can run without a prior result\n"
        unless $initial && !exists $initial->{handoff};
    return $artifact;
}

sub pinned_policy {
    my ($id) = @_;
    return unless -f $db;
    my ($row) = @{StateDB::query($db,"SELECT policy FROM instance_policy WHERE project=" . project()
        . ' AND instance=' . quote($id) . ';',1)};
    return $row ? JSON::PP->new->decode($row->{policy}) : undef;
}

sub pin_policy {
    my ($id,$policy) = @_;
    StateDB::transaction($db,"INSERT INTO instance_policy VALUES(" . project() . ',' . quote($id) . ','
        . payload($policy) . ") ON CONFLICT DO NOTHING;");
}

# Resolve context from the same immutable snapshot as the brief. The workflow
# still chooses the scope of any resulting Work.
sub contract_focus {
    my ($base,$entity) = @_;
    composer_error(68,'Invalid contract ID.') unless eval { TelosContracts::key($entity) };
    composer_error(69,'Select a contract from a published Project specification.')
        unless defined $base->{base_contracts};
    my $graph = JSON::PP->new->decode($base->{base_contracts});
    my ($item) = @{TelosContracts::linked_entities($graph,$entity)};
    composer_error(69,"Unknown contract '$entity' at this revision.") unless $item;
    return TelosContracts::serialize({spec=>"telos:spec:$base->{spec_id}:$base->{base_revision}",
        map { $_=>$item->{$_} } qw(id revision kind depends_on required_by)});
}

sub start_brief {
    my ($brief,$refs,$validate,$require_project) = @_;
    my $id = $brief->{id};
    my $project = project();
    my $instance = quote($id);
    my $inputs = payload($refs);
    my $focused = exists $brief->{entity};
    my $digest = TelosObligations::digest($focused ? {%$refs,entity=>$brief->{entity}} : $refs);
    my ($receipt) = @{StateDB::query($db,"SELECT * FROM workflow_brief_starts
        WHERE project=$project AND instance=$instance;",1)};
    my ($existing) = $receipt ? () : TelosInterview::rows('workflow','instance','list','--id',$id);
    my ($registry,$selection,$artifact,$discussion);
    unless ($receipt || ($existing && TelosInterview::is_interview($existing))) {
        $registry = runtime_configuration();
        $selection = $registry->{entry_points}{brief};
        $artifact = $registry->{workflows}{$selection} if defined $selection;
        if (exists $brief->{workspace_project}) {
            require Workspace;
            my ($context,$binding) = Workspace::discussion($brief,$artifact);
            $discussion = $binding;
            $refs = {%$refs,workspace_project=>$context};
            $inputs = payload({request_digest=>$digest,pinned=>$refs});
        } elsif ($artifact && $artifact->{project_specification}) {
            if ($focused && !defined $refs->{spec_id}) {
                my $root = ProjectSpecification::inspect();
                composer_error(69,'Select a contract from a published Project specification.')
                    if $root->{state} eq 'unbound' && !@{$root->{candidates}};
            }
            $refs = {%$refs,%{ProjectSpecification::pin($refs->{spec_id})}};
            $refs->{base_obligations} = JSON::PP->new->canonical->encode(
                TelosObligations::definitions(@$refs{qw(spec_id base_revision)})) if defined $refs->{spec_id};
            $refs->{focus} = contract_focus($refs,$brief->{entity}) if $focused;
            $inputs = payload({request_digest=>$digest,pinned=>$refs});
        }
    }
    composer_error(68,'Contract focus requires a Project specification workflow.')
        if $focused && !$receipt && !($artifact && $artifact->{project_specification});
    die "Submission requires a Project specification workflow\n"
        if $require_project && !$receipt && !($artifact && $artifact->{project_specification});
    Authorization::bind_submission('brief',$brief,$receipt // $existing);
    die "Configure Project Run grants before submitting a Workspace brief\n"
        if $require_project && !$brief->{authorization_id};
    my $shadow = Authorization::binding_id($brief);
    die "Workspace discussion requires a measured Run\n" if exists $brief->{workspace_project} && !$brief->{authorization_id};
    if ($receipt) {
        my $saved = JSON::PP->new->decode($receipt->{inputs});
        my $matches = exists $saved->{pinned} ? $digest eq $saved->{request_digest}
            : !$focused && JSON::PP->new->canonical->encode($refs) eq $receipt->{inputs};
        unless ($matches && ($receipt->{shadow_authorization_id}//'') eq ($shadow//'')) {
            exit 49 if $ENV{SERVITOR_API_ERRORS};
            die "Brief start was already recorded with different inputs\n";
        }
        $refs = $saved->{pinned} // $saved;
    } else {
        return unless $artifact;
        my $policy = configured_policy($artifact,$validate);
        Workspace::pin_discussion($policy,$discussion,$brief->{workspace_project}{from}) if $discussion;
        my $definition = $policy->{definition};
        activate($registry,$validate);
        StateDB::transaction($db,"INSERT INTO instance_policy VALUES($project,$instance," . payload($policy) . ");
            INSERT INTO workflow_brief_starts VALUES($project,$instance," . quote($selection) . ',' . quote($definition) . ",$inputs," . quote($shadow) . ");");
        $receipt = {definition=>$definition};
    }
    my $file = TelosInterview::refs_file($refs);
    my ($started) = TelosInterview::rows('workflow','instance','start','--definition',$receipt->{definition},'--revision',1,
        '--id',$id,'--refs-file',$file->filename,Authorization::binding_args($shadow));
    delete $started->{refs};
    $started->{node} = "workflow:$id";
    return $started;
}

sub composer_configuration {
    my ($registry) = @_;
    my %artifacts = %{$registry->{workflows}};
    my $default = $registry->{entry_points}{composer};
    my $brief = $registry->{entry_points}{brief};
    if (!exists $registry->{entry_points}{composer}) {
        if (defined $brief) {
            my $artifact = $artifacts{$brief};
            my @triggers = @{$artifact->{triggers} // []};
            die "Set entry_points.composer to choose among the brief workflow's triggers\n" if @triggers > 1;
            unless (@triggers) {
                my $bundled = artifact('builtin:telos-interview');
                my $trigger = $bundled->{triggers}[0];
                my %inputs = map { $_=>$trigger->{inputs}{$_} }
                    grep { $trigger->{inputs}{$_} !~ /\A(?:project\.|spec\.obligations\z)/ } keys %{$trigger->{inputs}};
                @triggers = ({%$trigger,label=>$brief,inputs=>\%inputs});
                $artifacts{$brief} = {%$artifact,triggers=>\@triggers};
            }
            $default = {selection=>$brief,trigger=>$triggers[0]{id}};
        } else {
            my $selection = 'builtin:interview';
            $artifacts{$selection} = artifact('builtin:telos-interview');
            $default = {selection=>$selection,trigger=>$artifacts{$selection}{triggers}[0]{id}};
        }
    }
    my @entries;
    for my $selection (keys %artifacts) {
        my $artifact = $artifacts{$selection};
        for my $trigger (@{$artifact->{triggers} // []}) {
            push @entries, {
                selection=>$selection, trigger=>$trigger->{id},
                revision=>sha256_hex($json->encode([$artifact,$trigger])),
                label=>$trigger->{label}, prompt=>$trigger->{prompt}, attachments=>$trigger->{attachments} // [],
                (grep { $_ eq 'spec.focus' } values %{$trigger->{inputs}}) ? (accepts_focus=>JSON::PP::true) : (),
                artifact=>$artifact, inputs=>$trigger->{inputs},
            };
        }
    }
    die "Invalid composer default in .servitor/workflows.json\n" unless ref($default) eq 'HASH'
        && keys(%$default) == 2 && grep {
            $_->{selection} eq ($default->{selection} // '') && $_->{trigger} eq ($default->{trigger} // '')
        } @entries;
    @entries = sort { $a->{label} cmp $b->{label} || $a->{selection} cmp $b->{selection}
        || $a->{trigger} cmp $b->{trigger} } @entries;
    return ($default,\@entries);
}

sub composer_catalog {
    my ($default,$entries) = composer_configuration(configuration());
    return {default=>$default,triggers=>[map { my %entry=%$_; delete @entry{qw(artifact inputs)}; \%entry } @$entries]};
}

sub composer_error {
    my ($code,$message) = @_;
    if ($ENV{SERVITOR_API_ERRORS}) { print STDERR "$message\n"; exit $code }
    die "$message\n";
}

sub composer_record {
    my ($where) = @_;
    return StateDB::query($db,"SELECT * FROM workflow_composer_starts WHERE $where;",1)->[0];
}

sub submit_composer {
    my ($request,$validate) = @_;
    my $project = project();
    my $operation = quote($request->{operation_id});
    my $where = "project=$project AND operation=$operation";
    my $record = composer_record($where);
    if ($record) {
        Authorization::bind_submission('composer',$request,JSON::PP->new->decode($record->{request}));
    } else {
        my ($registry,$entries);
        unless (eval { $registry = runtime_configuration(); (undef,$entries) = composer_configuration($registry); 1 }) {
            my $error = $@;
            chomp $error;
            composer_error(69,$error);
        }
        my ($entry) = grep { $_->{selection} eq $request->{selection} && $_->{trigger} eq $request->{trigger} } @$entries;
        composer_error(69,'The selected workflow trigger changed. Choose the destination again.')
            unless $entry && $entry->{revision} eq $request->{revision};
        my $text = $request->{text};
        my ($title) = ($text =~ /^\s*(\S[^\r\n]*)/);
        $title =~ s/\s+$//;
        my %fields = (text=>$text,title=>substr($title,0,100));
        my %bound = map { $_=>1 } values %{$entry->{inputs}};
        if ($bound{'project.delivery_target'} || $bound{'project.interpreter_provider'}) {
            my $delivery = Actualization::configuration();
            if ($delivery && $delivery->{mode}) {
                $fields{'project.delivery_target'} = $delivery->{target};
                $fields{'project.interpreter_provider'} = $delivery->{provider} // $delivery->{providers}{planning};
            }
        }
        my %base;
        composer_error(68,'Contract focus requires a specification attachment and a compatible workflow.')
            if exists $request->{entity} && (!$entry->{accepts_focus} || !$request->{spec});
        if (my $ref = $request->{spec}) {
            composer_error(68,'This workflow does not accept a specification attachment.') unless @{$entry->{attachments}};
            my ($id,$revision) = ($ref =~ /\Atelos:spec:([^:]+):([1-9][0-9]*)\z/);
            my ($spec) = TelosInterview::rows('telos','spec','show','--id',$id,'--revision',$revision);
            @base{qw(spec_id base_revision title base_body)} = @$spec{qw(id revision title body)};
            $base{base_contracts} = TelosContracts::serialize($spec->{contracts}) if $spec->{contracts};
            $base{base_authority} = TelosAuthority::serialize($spec->{authority}) if $spec->{authority};
        }
        if ($entry->{artifact}{project_specification}) {
            %base = (%base,%{ProjectSpecification::pin($base{spec_id})});
            $fields{'project.id'} = $base{project_id};
            $fields{'project.draft_id'} = $base{draft_id} if defined $base{draft_id};
        }
        if (my $id = $base{spec_id}) {
            my $revision = $base{base_revision};
            @fields{qw(title spec.ref spec.id spec.revision)} = ($base{title},"telos:spec:$id:$revision",$id,$revision);
            $fields{'spec.focus'} = contract_focus(\%base,$request->{entity}) if exists $request->{entity};
            $fields{'spec.contracts'} = $base{base_contracts} if defined $base{base_contracts};
            $fields{'spec.authority'} = $base{base_authority} if defined $base{base_authority};
            $fields{'spec.body'} = $base{base_body} if length($base{base_body}//'');
            $fields{'spec.obligations'} = JSON::PP->new->canonical->encode(TelosObligations::definitions($id,$revision))
                if $bound{'spec.obligations'};
        }
        my %refs = map { $_=>$fields{$entry->{inputs}{$_}} } grep { exists $fields{$entry->{inputs}{$_}} } keys %{$entry->{inputs}};
        my %definitions;
        my $policy = configured_policy($entry->{artifact},$validate,\%definitions);
        my $instance = quote('composer-' . sha256_hex($json->encode($request->{operation_id})));
        Authorization::bind_submission('composer',$request);
        my $values = join(',', $project, $operation, $instance, quote($policy->{definition}),
            payload($request), payload(\%refs), payload(\%definitions));
        StateDB::transaction($db,"INSERT INTO workflow_composer_starts(project,operation,instance,definition,request,inputs,definitions)
            VALUES($values) ON CONFLICT(project,operation) DO NOTHING;
            INSERT INTO instance_policy SELECT $project,$instance," . payload($policy) . " WHERE changes()=1;");
        $record = composer_record($where);
    }
    composer_error(69,'This submission ID has already been used with a different destination or draft.')
        unless JSON::PP->new->canonical->encode($request) eq $record->{request};
    return {id=>$record->{instance},node=>"workflow:$record->{instance}",operation_id=>$request->{operation_id},
        selection=>$request->{selection},trigger=>$request->{trigger},state=>$record->{state},
        Authorization::fields($request)};
}

sub reconcile_composer {
    my $project = project();
    my ($record) = @{StateDB::query($db,"SELECT * FROM workflow_composer_starts WHERE project=$project
        AND state IN ('queued','blocked') AND (retry_at IS NULL OR retry_at<=unixepoch())
        ORDER BY state='blocked',definitions IS NULL,rowid LIMIT 1;",1)};
    return unless $record;
    my ($instance,$operation) = @$record{qw(instance operation)};
    my $where = "project=$project AND operation=" . quote($operation);
    my $ok = eval {
        # Old submissions installed their definitions before recording the intent.
        if (defined $record->{definitions}) {
            my $definitions = JSON::PP->new->decode($record->{definitions});
            install_definition($_,$definitions->{$_}) for sort keys %$definitions;
        }
        my $file = TelosInterview::refs_file(JSON::PP->new->decode($record->{inputs}));
        TelosInterview::rows('workflow','instance','start','--definition',$record->{definition},'--revision',1,
            '--id',$instance,'--refs-file',$file->filename,
            Authorization::binding_args(Authorization::binding_id(JSON::PP->new->decode($record->{request}))));
        1;
    };
    unless ($ok) {
        my $error = $@;
        chomp $error;
        my $unchanged = defined($record->{error}) && $record->{error} eq $error;
        my $delay = $unchanged ? 60 : 5;
        StateDB::transaction($db,"UPDATE workflow_composer_starts SET state='blocked',error="
            . quote($error) . ",retry_at=unixepoch()+$delay WHERE $where;");
        return if $unchanged;
        return {event=>'composer_start_blocked',instance=>$instance,operation_id=>$operation,detail=>$error};
    }
    StateDB::transaction($db,"UPDATE workflow_composer_starts SET state='started',error=NULL,retry_at=NULL WHERE $where;");
    return {event=>'composer_started',instance=>$instance,operation_id=>$operation};
}

sub runtime_configuration {
    my $registry = configuration();
    require Actualization;
    unless (delivery_selection($registry)) {
        if (my $artifact = Actualization::compatibility_workflow()) {
            $registry->{workflows}{'builtin:delivery'} = $artifact;
        }
    }
    return $registry;
}

sub subscription_digest {
    my ($registry,$artifact,$sub,$defer) = @_;
    # Changes to installation authority apply to future events.
    # Existing receipts retain the policy pinned at activation.
    my $basis = [$artifact,$sub];
    push @$basis,$defer if $defer;
    my %grants;
    for my $stage (values %{$artifact->{policy}{states}}) {
        next unless ref($stage->{workflow_install}) eq 'HASH';
        for my $name (@{$stage->{workflow_install}{selections} // []}) {
            $grants{$name} = ($registry->{installation} // {})->{$name};
        }
    }
    push @$basis,\%grants if keys %grants;
    return sha256_hex($json->encode($basis));
}

# Freeze event ownership at the activation frontier. Retired subscribers
# finish their old range even if a newer configuration changes the route.
sub exclusive_routes {
    my ($registry) = @_;
    my %routes;
    for my $artifact (values %{$registry->{workflows}}) {
        next unless ref($artifact);
        for my $sub (@{$artifact->{subscriptions} // []}) {
            next unless ($sub->{routing}//'') eq 'exclusive';
            my $source = SubscriptionSources::source($sub);
            my %required = map { $_=>1 } (@{$sub->{require} // []},values %{$sub->{inputs}});
            my $route = {consumer=>$sub->{consumer},
                require=>[sort grep { !$source->{derived}{$_} } keys %required],
                unless_present=>[sort @{$sub->{unless_present} // []}]};
            my $key = "$sub->{event}/$sub->{version}";
            die "Conflicting exclusive subscriptions for $key\n"
                if $routes{$key} && $json->encode($routes{$key}) ne $json->encode($route);
            $routes{$key} = $route;
        }
    }
    return \%routes;
}

sub activate {
    my ($registry,$validate) = @_;
    my $project = project();
    my $rows = StateDB::query($db,"SELECT * FROM workflow_subscriptions WHERE project=$project AND through_sequence IS NULL;",1);
    my %live = map { join('/',@$_{qw(selection subscription)})=>$_ } @$rows;
    my @changes;
    my $routes = exclusive_routes($registry);
    for my $selection (sort keys %{$registry->{workflows}}) {
        my $artifact = $registry->{workflows}{$selection};
        next unless ref($artifact);
        for my $sub (@{$artifact->{subscriptions} // []}) {
            my $key = "$selection/$sub->{id}";
            my $previous = delete $live{$key};
            my $defer = $sub->{routing} ? undef : $routes->{"$sub->{event}/$sub->{version}"};
            my $digest = subscription_digest($registry,$artifact,$sub,$defer);
            next if $previous && $previous->{digest} eq $digest;
            my $policy = configured_policy($artifact,$validate);
            my $body = {definition=>$policy->{definition},policy=>$policy,subscription=>$sub,selection=>$selection,
                compatibility=>$artifact->{compatibility},($defer ? (defer_to=>$defer) : ())};
            push @changes, [$selection,$sub->{id},$digest,$body,$previous,$artifact->{compatibility}];
        }
    }
    return unless @changes || keys %live;
    my %heads;
    my $frontier = sub {
        my ($sub) = @_;
        my $source = SubscriptionSources::source($sub);
        return $heads{$sub->{event}}{$sub->{version}} //= $source->{frontier}->($db,$project);
    };
    my $close = sub {
        my ($row) = @_;
        my $old = JSON::PP->new->decode($row->{body})->{subscription};
        my $through = $frontier->($old);
        return "UPDATE workflow_subscriptions SET through_sequence=$through WHERE id=$row->{id};";
    };
    my $sql = '';
    for my $change (@changes) {
        my ($selection,$subscription,$digest,$body,$previous,$compatibility) = @$change;
        $sql .= $close->($previous) if $previous;
        my $values = join(',',map { quote($_) } ($selection,$subscription,$digest));
        my $sub = $body->{subscription};
        my $cursor = $frontier->($sub);
        if ($compatibility && !$previous && SubscriptionSources::source($sub)->{replay_history}) {
            my ($history) = @{StateDB::query($db,"SELECT max(through_sequence) AS last
                FROM workflow_subscriptions WHERE project=$project AND selection=" . quote($selection) .
                ' AND subscription=' . quote($subscription) .
                q{ AND json_extract(body,'$.subscription.event')=} . quote($sub->{event}) .
                q{ AND CAST(json_extract(body,'$.subscription.version') AS TEXT)=} . quote($sub->{version}),1)};
            $cursor = $history->{last} // 0;
        }
        $sql .= "INSERT INTO workflow_subscriptions(project,selection,subscription,digest,body,cursor)
                 VALUES($project,$values," . payload($body) . ",$cursor);";
    }
    for my $previous (values %live) {
        $sql .= $close->($previous);
    }
    StateDB::transaction($db,$sql);
    return 1;
}

sub matches_event {
    my ($rule,$event) = @_;
    return 0 if grep { defined $event->{$_} } @{$rule->{unless_present} // []};
    return !grep { !defined $event->{$_} } @{$rule->{require} // []};
}

sub receipt_sql {
    my ($source,$body,$event) = @_;
    my $id = $source->{id};
    my $sub = $body->{subscription};
    my $sequence = $event->{sequence};
    my $missing = !matches_event($sub,$event)
        || ($body->{defer_to} && matches_event($body->{defer_to},$event))
        || grep { !defined $event->{$_} } values %{$sub->{inputs}};
    my $instance;
    my $sql = '';
    if (!$missing) {
        # A named consumer retains its identity across selection renames
        # and copies. Existing subscriptions remain independent by default.
        my $identity = defined $sub->{consumer}
            ? ['consumer',ProjectScope::key(),$sub->{event},$sub->{consumer},$event->{id}]
            : [ProjectScope::key(),@$source{qw(selection subscription)},$event->{id}];
        $instance = 'subscription-' . sha256_hex($json->encode($identity));
        my $refs = {map { $_=>$event->{$sub->{inputs}{$_}} } keys %{$sub->{inputs}}};
        my $optional = $sub->{optional_inputs} // {};
        for my $dest (keys %$optional) {
            my $value = $event->{$optional->{$dest}};
            $refs->{$dest} = $value if defined $value;
        }
        $refs->{title} //= $source->{selection};
        $refs->{trigger} = $event->{id};
        $body->{refs} = $refs;
        my $field = SubscriptionSources::source($sub)->{origin_instance};
        if (defined $field && defined $event->{$field}) {
            my ($origin) = TelosInterview::rows('workflow','instance','list','--id',$event->{$field});
            die "Stalled delivery lost its Run binding\n" if $sub->{scope}
                && (!$origin || !$origin->{authorization_id} || $origin->{authorization_id} ne $event->{authorization_id});
            $body = {%$body,Authorization::fields($origin)} if $origin;
        }
    }
    my $unique = defined($instance) && defined($sub->{consumer})
        ? " AND NOT EXISTS (SELECT 1 FROM workflow_subscription_receipts WHERE sequence=$sequence AND instance="
            . quote($instance) . ")" : '';
    $sql .= "INSERT INTO workflow_subscription_receipts(subscription,sequence,instance,state,detail)
             SELECT $id,$sequence," . quote($instance) . ',' . quote($missing ? 'ignored' : 'pending')
          . ',' . ($missing ? 'NULL' : payload($body)) . " WHERE 1$unique
             ON CONFLICT(subscription,sequence) DO NOTHING;
             UPDATE workflow_subscriptions SET cursor=$sequence WHERE id=$id;";
    return $sql;
}

# Called under the project step lock with a material projection. A quiet
# event targets only bindings that have not already seen this snapshot.
sub offer_quiescence {
    my ($snapshot) = @_;
    my $delivery = $snapshot->{delivery};
    my $scope = $delivery ? 'stalled_delivery' : '';
    my $project = project();
    my $digest = sha256_hex($json->encode($snapshot));
    my $key = quote($digest);
    my $sources = StateDB::query($db,"SELECT s.* FROM workflow_subscriptions s
        WHERE s.project=$project AND s.through_sequence IS NULL
          AND json_extract(s.body,'\$.subscription.event')='project.quiescent'
          AND coalesce(json_extract(s.body,'\$.subscription.scope'),'')='$scope'
          AND NOT EXISTS (SELECT 1 FROM quiescence_bindings b WHERE b.project=s.project
            AND b.selection=s.selection AND b.name=s.subscription AND b.policy_digest=s.digest AND b.digest=$key)
        ORDER BY s.id",1);
    return unless @$sources;
    my $type = {event=>'project.quiescent',version=>1};
    my $next = SubscriptionSources::source($type)->{frontier}->($db,$project) + 1;
    my $event = {type=>$type->{event},version=>1,id=>"quiescence:$next",sequence=>$next,
        snapshot=>"snapshot:$digest",digest=>$digest};
    if ($delivery) {
        # A scoped observation has one owner even if the workflow is
        # installed under multiple names. Keep the public event small.
        @$sources = ($sources->[0]);
    }
    my $sql = "INSERT INTO project_snapshots(project,digest,body) VALUES($project,$key," . payload($snapshot) . ")
        ON CONFLICT(project,digest) DO NOTHING;
        INSERT INTO quiescence_events(project,sequence,digest) VALUES($project,$next,$key);";
    for my $source (@$sources) {
        my $body = JSON::PP->new->decode($source->{body});
        my $inputs = $event;
        if ($delivery) {
            $inputs = {%$event,%{$snapshot->{inputs}},instance=>$delivery->{instance},
                authorization_id=>$delivery->{authorization_id},selection=>$delivery->{selection},
                evidence=>JSON::PP->new->canonical->encode($delivery)};
            my %siblings = map { $_=>1 } @{$snapshot->{siblings}};
            # Narrow the pinned authority before the observer sees a
            # catalog. These restrictions never come from executor refs.
            for my $stage (values %{$body->{policy}{states}}) {
                if (my $install = $stage->{workflow_install}) {
                    delete @{$install->{scope}}{keys %siblings};
                }
                if (my $select = $stage->{workflow_select}) {
                    $select->{selections} = [grep { !$siblings{$_} } @{$select->{selections}}];
                    $select->{continuation} = {map { $_=>$delivery->{$_} } qw(instance selection revision artifact_digest)};
                }
            }
        }
        $sql .= receipt_sql($source,$body,$inputs);
        $sql .= "INSERT INTO quiescence_bindings(project,selection,name,policy_digest,digest,subscription,sequence)
            SELECT project,selection,subscription,digest,$key,id,$next FROM workflow_subscriptions WHERE id=$source->{id};";
    }
    # Subscribers that already saw this snapshot have consumed this sequence too.
    $sql .= "UPDATE workflow_subscriptions SET cursor=$next WHERE project=$project
        AND through_sequence IS NULL AND cursor<$next
        AND json_extract(body,'\$.subscription.event')='project.quiescent';";
    StateDB::transaction($db,$sql);
    return $event;
}

sub reconcile {
    my ($registry,$validate,$pass) = @_;
    $pass->{changed} = activate($registry,$validate) ? 1 : 0;
    my $project = project();
    my $sources = StateDB::query($db,"SELECT * FROM workflow_subscriptions WHERE project=$project
        AND (through_sequence IS NULL OR cursor<through_sequence OR EXISTS (
            SELECT 1 FROM quiescence_bindings b JOIN workflow_subscription_receipts r USING(subscription,sequence)
            WHERE b.subscription=workflow_subscriptions.id AND r.state IN ('pending','blocked'))) ORDER BY id;",1);
    for my $source (@$sources) {
        my $body = JSON::PP->new->decode($source->{body});
        my $sub = $body->{subscription};
        if ($sub->{event} eq 'project.quiescent') {
            $pass->{$sub->{scope} ? 'stalled' : 'quiet'} = 1;
        }
        my $reader = SubscriptionSources::source($sub)->{read} or next;
        my $event = $reader->($db,$project,$source,$sub);
        next unless $event;
        $pass->{changed} = 1;
        StateDB::transaction($db,receipt_sql($source,$body,$event));
    }
    my $pending = StateDB::query($db,"SELECT r.* FROM workflow_subscription_receipts r
        JOIN workflow_subscriptions s ON s.id=r.subscription WHERE s.project=$project
        AND json_extract(s.body,'\$.subscription.event') != 'project.quiescent'
        AND (r.state='pending' OR (r.state='blocked' AND r.retry_at<=unixepoch()))
        ORDER BY r.state='blocked',r.sequence,r.subscription;",1);
    for my $receipt (@$pending) {
        my $result = dispatch($receipt);
        return $result if $result;
    }
    return;
}

sub dispatch {
    my ($pending) = @_;
    my $where = "subscription=$pending->{subscription} AND sequence=$pending->{sequence}";
    # Older dispatchers cleared detail on skip/reuse, then overwrote the
    # disposition with an empty error. The instance identifies which survived.
    if ($pending->{state} eq 'blocked' && !defined($pending->{detail})
        && defined($pending->{error}) && $pending->{error} eq '') {
        StateDB::transaction($db,"UPDATE workflow_subscription_receipts
            SET state=CASE WHEN instance IS NULL THEN 'ignored' ELSE 'started' END,
                error=NULL,retry_at=NULL WHERE $where;");
        return;
    }
    my $event;
    my $ok = eval { $event = dispatch_pending($pending,$where); 1 };
    return $event if $ok;
    my $error = quote($@);
    StateDB::transaction($db,"UPDATE workflow_subscription_receipts
        SET state='blocked',error=$error,retry_at=unixepoch()+5 WHERE $where;");
    return {event=>'subscription_blocked',instance=>$pending->{instance}};
}

# No event is a successful result for a wait or a silent disposition.
sub dispatch_pending {
    my ($pending,$where) = @_;
    my $body = JSON::PP->new->decode($pending->{detail});
    my $instance = $pending->{instance};
    my $prepare = $body->{subscription}{prepare};
    my $operation = $prepare && $preparers{$prepare->{operation}};
    unless ($body->{prepared}) {
        if ($prepare) {
            die "Unknown pinned subscription preparation operation\n" unless $operation;
            my $start = $operation->{prepare}->($body);
            unless ($start) {
                StateDB::transaction($db,"UPDATE workflow_subscription_receipts
                    SET state='pending',error=NULL,retry_at=NULL WHERE $where;")
                    if $pending->{state} eq 'blocked';
                return;
            }
            if ($start->{existing} || $start->{skip}) {
                my $state = $start->{existing} ? 'started' : 'ignored';
                StateDB::transaction($db,"UPDATE workflow_subscription_receipts SET state='$state',instance="
                    . quote($start->{existing}) . ",detail=NULL,error=NULL,retry_at=NULL WHERE $where;");
                return $start->{receipt};
            }
            $body->{refs} = $start->{refs};
        }
        $body->{prepared} = 1;
        StateDB::transaction($db,"UPDATE workflow_subscription_receipts SET detail=" . payload($body) . " WHERE $where;
            INSERT INTO instance_policy VALUES(" . project() . ',' . quote($instance) . ','
            . payload($body->{policy}) . ");");
    }
    my $file = TelosInterview::refs_file($body->{refs});
    TelosInterview::rows('workflow','instance','start','--definition',$body->{definition},'--revision',1,
        '--id',$instance,'--refs-file',$file->filename,Authorization::binding_args(Authorization::binding_id($body)));
    StateDB::transaction($db,"UPDATE workflow_subscription_receipts
        SET state='started',detail=NULL,error=NULL,retry_at=NULL WHERE $where;");
    return {event=>$operation ? $operation->{started} : 'subscription_started',instance=>$instance};
}

# Reconcile a committed Workflow start even if its subscription has since
# been removed. Replaying the pinned start verifies its identity and inputs.
sub quiet_pending {
    my $project = project();
    return StateDB::query($db,"SELECT r.*,b.digest,s.through_sequence,
        json_extract(s.body,'\$.subscription.scope') AS scope FROM quiescence_bindings b
        JOIN workflow_subscription_receipts r USING(subscription,sequence)
        JOIN workflow_subscriptions s ON s.id=r.subscription
        WHERE b.project=$project AND r.state IN ('pending','blocked')
        ORDER BY b.sequence,r.subscription",1);
}

# Match the durable offer, even after the subscription changes. The observer
# and its selected successor both need the original Work to remain open.
sub obsolete_continuation {
    my ($instance) = @_;
    # Setup and ordinary selected deliveries carry the immutable Work ref
    # directly. Improvement also has a snapshot for custom subscriptions
    # that omit that optional input.
    my $work = $instance->{refs}{requested_work};
    return 'Requested Work is no longer open at its original revision.'
        if defined $work && exists $instance->{refs}{work_request} && !TelosWork::is_open($work);
    my $parent = ($instance->{predecessor}//{})->{instance};
    return unless defined $parent || ($instance->{refs}{trigger}//'') =~ /\Aquiescence:/;
    my $project = project();
    my $origin = quote($parent // $instance->{id});
    my ($row) = @{StateDB::query($db,"SELECT json_extract(p.body,'\$.delivery.requested_work') AS work
        FROM quiescence_bindings b JOIN project_snapshots p USING(project,digest)
        JOIN workflow_subscription_receipts r USING(subscription,sequence)
        WHERE b.project=$project AND r.instance=$origin
          AND json_type(p.body,'\$.delivery.requested_work')='text'",1)};
    return 'Corrective Work is no longer open at its original revision.'
        if $row && !TelosWork::is_open($row->{work});
    return;
}

sub stalled_start {
    my ($pending) = @_;
    require ProjectDeliveries;
    return quiet_start($pending,ProjectDeliveries::stalled($db,project()));
}

sub quiet_start {
    my ($pending,@snapshots) = @_;
    my %current = map { sha256_hex($json->encode($_))=>1 } @snapshots;
    for my $r (@$pending) {
        next if !defined($r->{through_sequence}) && $current{$r->{digest}};
        my $reason = defined($r->{through_sequence}) ? 'subscription retired' : 'snapshot superseded';
        StateDB::transaction($db,"UPDATE workflow_subscription_receipts SET state='ignored',
            error='$reason',retry_at=NULL,detail=NULL
            WHERE subscription=$r->{subscription} AND sequence=$r->{sequence};");
        return {event=>'subscription_ignored',instance=>$r->{instance},detail=>$reason};
    }
    for my $candidate (@snapshots) {
        # Never offer the same objective to another binding while pending.
        next if $candidate->{delivery} && grep { $_->{digest} eq sha256_hex($json->encode($candidate)) } @$pending;
        if (my $event = offer_quiescence($candidate)) {
            return {event=>'quiescence_offered',%$event};
        }
    }
    for my $r (@$pending) {
        next if ($r->{retry_at}//0) > time;
        return dispatch($r);
    }
    return;
}

sub receipts {
    my $project = project();
    return () unless -f $db;
    my %tables = map { $_->{name}=>1 } @{StateDB::query($db,
        "SELECT name FROM sqlite_master WHERE name IN ('workflow_subscription_receipts','quiescence_bindings')",1)};
    return () unless $tables{workflow_subscription_receipts};
    # Read-only inspection must still work before the first schema 8 step.
    my ($fields,$join) = $tables{quiescence_bindings}
        ? (",b.digest,'snapshot:'||b.digest AS snapshot",
           'LEFT JOIN quiescence_bindings b ON b.subscription=r.subscription AND b.sequence=r.sequence')
        : ('','');
    return @{StateDB::query($db,"SELECT s.selection,s.subscription,r.sequence,r.instance,r.state,r.error,
        json_extract(s.body,'\$.subscription.event') AS event$fields
        FROM workflow_subscription_receipts r JOIN workflow_subscriptions s ON s.id=r.subscription
        $join
        WHERE s.project=$project ORDER BY r.sequence,s.selection,s.subscription;",1)};
}

1;
