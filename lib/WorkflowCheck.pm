package WorkflowCheck;

use strict;
use warnings;
use Cwd qw(abs_path);
use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK);
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use CommandStream ();
use JSON::PP;
use POSIX qw(_exit);
use ProjectWorkflows ();
use ProviderAdapter ();
use ExecutorProfiles ();
use Runs ();

my $json = JSON::PP->new->canonical->utf8;

# Validate in scratch and retain the resolved policy without installing it.
sub prepare {
    my ($root,$source,$selection,$validate,$scratch,$registry,$context) = @_;
    my $project = Runs::project();
    my $artifact = ProjectWorkflows::artifact($source,$project,
        ProjectWorkflows::bindings($registry // ProjectWorkflows::registry(),$selection));
    my $workflows = $registry ? $registry->{workflows} : {};
    ProjectWorkflows::validate_instructions({%$workflows,$selection=>$artifact});
    return prepare_artifact($root,$source,$selection,$validate,$artifact,$scratch,undef,$context);
}

sub prepare_artifact {
    my ($root,$source,$selection,$validate,$artifact,$scratch,$definitions,$context) = @_;
    $definitions //= {};
    my $policy = ProjectWorkflows::configured_policy($artifact,$validate,$definitions);

    $scratch //= tempdir(CLEANUP=>1);
    {
        local $ENV{XDG_STATE_HOME} = "$scratch/validation";
        for my $id (sort keys %$definitions) {
            my ($status,undef,$error) = command($json->encode($definitions->{$id}),"$root/workflow",
                'definition','publish','--id',$id,'--expected',0,'--file','-');
            die "$id: $error" if $status;
        }
    }

    my @stages;
    validate_stages($artifact,$policy,$selection,\@stages,$context // {});
    return ({source=>$source,artifact=>$artifact,policy=>$policy},\@stages);
}

sub checked {
    my ($root,$selection,$probe,$refs,$validate) = @_;
    my $project = Runs::project();
    my $registry = ProjectWorkflows::registry();
    my $source = $selection =~ /\Abuiltin:/ ? $selection : $registry->{workflows}{$selection};
    die "Unknown workflow selection '$selection'\n" unless defined $source && !ref($source);
    my $scratch = tempdir(CLEANUP=>1);
    my @errors;
    my ($prepared,$stages) = prepare($root,$source,$selection,$validate,$scratch,$registry,{errors=>\@errors});
    my $policy = $prepared->{policy};
    my @stages = @$stages;
    return {selection=>$selection,ok=>JSON::PP::false,stages=>\@stages,error=>join("\n",@errors)}
        if @errors;
    if (defined $probe) {
        my ($stage) = grep { $_->{workflow} eq $selection && $_->{stage} eq $probe } @stages;
        die "Unknown policy stage '$probe'\n" unless $stage;
        die "A job needs a submitted Work candidate and cannot be probed directly\n"
            if $policy->{states}{$probe}{job};
        my $executor = $policy->{states}{$probe}{executor}
            or die "Stage '$probe' has no local executor to probe\n";
        my $result = probe_executor($root,$project,$scratch,$policy,$executor,$probe,$refs);
        @{$stage}{qw(startup detail)} = @$result{qw(status detail)};
    }
    my $ok = !defined($probe) || grep { $_->{startup} eq 'exercised' } @stages;
    return {selection=>$selection,ok=>($ok ? JSON::PP::true : JSON::PP::false),stages=>\@stages};
}

# Run this both in the static checker and against the actual visit before
# reserving it. Manually edited project workflows may never have been checked.
sub catalog_edges {
    my ($stage,$label,$edges) = @_;
    my ($op,$success,$ref) = $stage->{workflow_select}
        ? ($stage->{workflow_select},'selected','selection')
        : ($stage->{workflow_install},'installed','installation');
    my %by_name = map { $_->{name}=>$_ } @$edges;
    for my $result ($success,'rejected') {
        my $edge = $by_name{$op->{$result}};
        my %available = ($ref=>1);
        $available{rationale} = 1 if $result eq 'selected';
        $available{successors} = 1 if $result eq 'selected' && $op->{handoff};
        die "$label: expected $result transition accepting the $ref receipt\n"
            unless $edge && !grep { !$available{$_} } @{$edge->{requires} // []};
    }
}

sub validate_stages {
    my ($artifact,$policy,$label,$report,$context) = @_;
    my %states = map { $_=>1 } @{$artifact->{definition}{states}};
    my %terminal = map { $_=>1 } @{$artifact->{definition}{terminal} // []};
    my %edges = map { ("$_->{from}\0$_->{name}" => $_) } @{$artifact->{definition}{transitions}};
    for my $visit (sort keys %{$policy->{states}}) {
        die "$label/$visit: policy stage must name a nonterminal workflow state\n"
            unless $states{$visit} && !$terminal{$visit};
        my $stage = $policy->{states}{$visit};
        my $entry = {workflow=>$label,stage=>$visit,validation=>'validated',startup=>'not_exercised'};
        if ($stage->{workflow_select} || $stage->{workflow_install}) {
            die "$label/$visit: catalog operation requires an incoming proposal\n"
                if $visit eq $artifact->{definition}{initial};
            if (my $select = $stage->{workflow_select}) {
                if ($select->{handoff}) {
                    my $edge = $edges{"$visit\0$select->{selected}"};
                    die "$label/$visit: selection handoff requires a terminal success transition\n"
                        unless $edge && $terminal{$edge->{to}};
                }
                my @incoming = grep { $_->{to} eq $visit } @{$artifact->{definition}{transitions}};
                die "$label/$visit: workflow choice requires a proposal from a catalog visit\n"
                    unless @incoming && !grep {
                        my $origin = $policy->{states}{$_->{from}};
                        !$origin || !$origin->{workflow_catalog}
                            || !(grep { $_ eq $select->{request_ref} } @{$_->{requires} // []})
                    } @incoming;
            }
            catalog_edges($stage,"$label/$visit",
                [grep { $_->{from} eq $visit } @{$artifact->{definition}{transitions}}]);
        } elsif (my $h = $stage->{handoff}) {
            my $edge = $edges{"$visit\0$h->{transition}"};
            my %available = map { $_=>1 } ($h->{targets} ? 'successors' : qw(successor selection));
            die "$label/$visit: handoff requires an incoming result and a terminal transition\n"
                unless $visit ne $artifact->{definition}{initial} && $edge && $terminal{$edge->{to}}
                    && !grep { !$available{$_} } @{$edge->{requires} // []};
            # Resolve just one hop. Correction paths may point back here.
            ProjectWorkflows::successor_artifact($_) for @{$h->{targets} // [$h]};
            if ($h->{targets}) {
                $entry->{selections} = [map { $_->{selection} } @{$h->{targets}}];
            } else {
                $entry->{selection} = $h->{selection};
            }
        } elsif (my $decision = $stage->{decision}) {
            die "$label/$visit: expected decision choices\n"
                unless ref($decision->{choices}) eq 'ARRAY' && @{$decision->{choices}};
            for my $choice (@{$decision->{choices}}) {
                my $name = ref($choice) eq 'HASH' ? $choice->{edge} : undef;
                my $edge = defined($name) && !ref($name) && $edges{"$visit\0$name"};
                die "$label/$visit: decision choice must name a transition from this stage\n" unless $edge;
                my ($text,$subject,$preview) = @$choice{qw(text_ref bind_subject bind_preview)};
                my %supplied = map { $_=>1 } grep { defined } (
                    ($choice->{text} // '') eq 'required' ? $text : undef, $subject, $preview);
                if (exists $choice->{bind_preview}) {
                    die "$label/$visit: decision choice cannot bind a missing preview\n"
                        unless grep { exists $decision->{$_} } qw(preview preview_ref preview_refs);
                    die "$label/$visit: preview needs a distinct reference\n"
                        if !defined($preview) || ref($preview) || $preview !~ /\A[a-zA-Z0-9_-]+\z/
                            || grep { defined($_) && $_ eq $preview } ($text,$subject);
                }
                for my $ref (@{$edge->{requires} // []}) {
                    die "$label/$visit: decision choice '$name' does not supply required ref '$ref'\n"
                        unless $supplied{$ref};
                }
            }
        } else {
            if (exists $stage->{executor_profile}) {
                my $catalog = $context->{profiles} //= ExecutorProfiles::catalog();
                my $name = ExecutorProfiles::stage_profile($catalog,$stage);
                my $inspect = $context->{errors} && ($stage->{requires_capabilities} || $stage->{retained_candidate});
                my ($routes,$blocked) = ExecutorProfiles::inspect($catalog,$name,$inspect);
                # Validate every declared adapter, including unused fallbacks.
                for my $route (@$routes) {
                    my $provider = $route->{provider};
                    die "$label/$visit: provider '$provider' in executor profile '$name' is unavailable\n"
                        if $blocked->{providers}{$provider};
                }
                $entry->{executor_profile} = $name;
                $entry->{routes} = $routes;
                if ($inspect) {
                    my ($eligible,$details) = ExecutionCapabilities::assess($catalog,$stage,$routes);
                    $entry->{capabilities} = $details;
                    push @{$context->{errors}},ExecutionCapabilities::failure("$label/$visit",$details)
                        unless @$eligible;
                }
            } elsif (!grep { defined $stage->{$_} } qw(executor effect publish_ref publish_ref_input)) {
                die "$label/$visit: provider '$stage->{provider}' is unavailable\n"
                    unless ProviderAdapter::available($stage->{provider});
            }
            if (my $provider = ($stage->{followups} // {})->{investigate}) {
                die "$label/$visit: investigation provider '$provider' is unavailable\n"
                    unless ProviderAdapter::available($provider);
            }
            my $grants = $stage->{followups} // {};
            for my $provider ($grants->{replan},($grants->{improve} // {})->{candidate}) {
                next unless defined $provider;
                die "$label/$visit: strategy provider '$provider' is unavailable\n"
                    unless ProviderAdapter::available($provider);
            }
            if ($stage->{job}) {
                require WorkflowJob;
                WorkflowJob::validate_edges($artifact,$policy,$visit);
                $entry->{named_check} = $stage->{job}{name} if $stage->{job}{name};
            }
            if (my $deadline = ExecutorProfiles::read_only_deadline($stage)) {
                @{$entry}{qw(attempt_timeout_seconds timeout_retries)} = @$deadline{qw(attempt_timeout_seconds timeout_retries)};
            }
            if ($stage->{delivery_check}) {
                require DeliveryEvidence;
                require WorkflowStatus;
                my $check = DeliveryEvidence::effective_check($stage);
                $entry->{attempt_timeout_seconds} = $check->{attempt_timeout_seconds}
                    if exists $check->{attempt_timeout_seconds};
                $entry->{timeout_retries} = $check->{timeout_retries}
                    if exists $check->{timeout_retries};
                my @incoming = grep { $_->{to} eq $visit } values %edges;
                die "$label/$visit: delivery check needs an incoming candidate\n"
                    unless $visit ne $artifact->{definition}{initial} && @incoming
                        && !grep { !(grep { $_ eq 'candidate' } @{$_->{requires} // []}) } @incoming;
                my %ends = map { $_=>WorkflowStatus::outcome({terminal=>1,state=>$_,
                    declared_outcome=>($artifact->{definition}{terminal_outcomes} // {})->{$_}}) } keys %terminal;
                DeliveryEvidence::edges($stage,[grep { $_->{from} eq $visit } values %edges],\%ends);
            }
            if (my $name = $stage->{invalid_result}) {
                my $edge = $edges{"$visit\0$name"};
                die "$label/$visit: invalid_result must name a correction transition accepting a diagnostic\n"
                    unless $edge && !$terminal{$edge->{to}}
                        && !grep { $_ ne 'diagnostic' } @{$edge->{requires} // []};
            }
            my @outcomes = ($stage->{outcomes});
            push @outcomes, values %$_ for values %{$stage->{outcomes_by_input} // {}};
            for my $mapping (@outcomes) {
                for my $outcome (sort keys %$mapping) {
                    my $name = $mapping->{$outcome};
                    die "$label/$visit: outcome '$outcome' names an unknown transition\n"
                        if defined($name) && (ref($name) || !$edges{"$visit\0$name"});
                }
            }
        }
        push @$report, $entry;
    }
    for my $child (sort keys %{$artifact->{children} // {}}) {
        validate_stages($artifact->{children}{$child},$policy->{children}{$child},"$label/$child",$report,$context);
    }
}

sub command {
    my ($input,@argv) = @_;
    my $in = CommandStream::scratch();
    my $out = CommandStream::scratch();
    my $err = CommandStream::scratch();
    print {$in} $input // '' or die "Write check input: $!\n";
    seek($in,0,0) or die "Read check input: $!\n";
    my $pid = fork();
    die "Fork workflow check: $!\n" unless defined $pid;
    unless ($pid) {
        open STDIN,'<&',$in or _exit(126);
        open STDOUT,'>&',$out or _exit(126);
        open STDERR,'>&',$err or _exit(126);
        exec @argv or do { print STDERR "$argv[0]: $!\n"; _exit(127) };
    }
    waitpid($pid,0) or die "Wait for workflow check: $!\n";
    my $status = $?;
    seek($_,0,0) or die "Read check output: $!\n" for ($out,$err);
    local $/;
    return ($status,scalar(<$out>) // '',scalar(<$err>) // '');
}

sub git {
    my (@args) = @_;
    my ($status,$output,$error) = command('', 'git', @args);
    die "Git snapshot: $error" if $status;
    return $output;
}

sub snapshot {
    my ($project,$checkout) = @_;
    local %ENV = %ENV;
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    @ENV{qw(GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_TERMINAL_PROMPT)} = ('/dev/null','/dev/null',0);
    make_path($checkout);
    if (-e "$project/.git") {
        my $head = git('-C',$project,'rev-parse','--verify','HEAD');
        chomp $head;
        git('clone','--quiet','--mirror','--no-local','--template=','--',$project,"$checkout/.git");
        git('-C',$checkout,'config','core.bare','false');
        git('-C',$checkout,'config','--remove-section','remote.origin');
        git('-C',$checkout,'update-ref','--no-deref','HEAD',$head);
        git('-C',$checkout,'read-tree',$head);
    } else {
        die "Startup probes require a Git checkout\n";
    }
    for my $path (split /\0/,git('-C',$project,'ls-files','-z','--cached','--others','--exclude-standard')) {
        my $from = "$project/$path";
        my $parent = dirname($from);
        next unless (abs_path($parent) // '') eq $parent;
        my $to = "$checkout/$path";
        die "Probe snapshot path changed while copying: $path\n" if -l $to && !-l $from;
        if (-l $from) {
            make_path(dirname($to));
            symlink(readlink($from),$to) or die "Copy probe symlink $path: $!\n" unless -l $to;
        } elsif (-f $from) {
            make_path(dirname($to));
            copy($from,$to) or die "Copy probe input $path: $!\n";
            chmod((stat($from))[2] & 0777,$to) or die "Set probe input mode $path: $!\n";
        }
    }
}

sub executable {
    my ($name) = @_;
    for my $dir (split /:/,$ENV{PATH} // '') {
        next unless length $dir;
        my $path = "$dir/$name";
        return abs_path($path) if -f $path && -x _;
    }
    return;
}

sub probe_executor {
    my ($root,$project,$scratch,$policy,$executor,$visit,$refs) = @_;
    my $sandbox = executable('bwrap') or die "Startup probes require Bubblewrap (bwrap) on PATH\n";
    my $node = executable('node') or die "Startup probes require Node.js on PATH\n";
    die "Startup probes require an executor inside the project checkout\n"
        unless index($executor,"$project/") == 0;
    my $relative = substr($executor,length($project)+1);
    my $checkout = "$scratch/project";
    snapshot($project,$checkout);
    die "Executor is absent from the Git snapshot: $relative\n" unless -x "$checkout/$relative";
    make_path("$scratch/bin","$scratch/home","$scratch/state");
    open my $stub,'>',"$scratch/bin/copilot" or die "Create probe provider stub: $!\n";
    print {$stub} "#!/bin/sh\nprintf '%s\\n' 'Provider launch blocked in workflow check.' >&2\nexit 1\n";
    close $stub or die "Write probe provider stub: $!\n";
    chmod 0700,"$scratch/bin/copilot" or die "Set probe provider mode: $!\n";

    my $cwd = '/check/project';
    my $request = {
        instance=>('composer-' . ('0' x 64)), sequence=>0, visit=>$visit,
        definition=>$policy->{definition},revision=>1,refs=>{brief=>'Workflow startup check',%$refs},
        executor=>"$cwd/$relative",cwd=>$cwd,
        launch_id=>'00000000-0000-4000-8000-000000000001',queue_id=>'workflow-check',
    };
    my @mounts = map { ('--ro-bind',$_,$_) } grep { -d $_ } qw(/usr /bin /lib /lib64);
    my ($status,$out,$error) = command($json->encode($request),
        'timeout','-k','2','45',$sandbox,'--unshare-all','--die-with-parent','--new-session',
        '--cap-drop','ALL','--clearenv',@mounts,'--proc','/proc','--dev','/dev','--tmpfs','/tmp',
        '--ro-bind',$root,'/servitor','--ro-bind',$node,'/runtime/node',
        '--bind',$scratch,'/check','--chdir',$cwd,
        '--setenv','PATH','/check/bin:/runtime:/servitor/bin:/usr/bin:/bin',
        '--setenv','HOME','/check/home','--setenv','XDG_STATE_HOME','/check/state',
        '--setenv','GIT_CONFIG_NOSYSTEM','1','--setenv','GIT_TERMINAL_PROMPT','0',
        '--setenv','SERVITOR_WORKFLOW_CHECK_RECEIPT','/check/provider-receipt.json',
        '--',"$cwd/$relative");
    if (sysopen(my $receipt,"$scratch/provider-receipt.json",O_RDONLY | O_NOFOLLOW | O_NONBLOCK)) {
        if (-f $receipt && -s _ <= 8192) {
            local $/;
            my $record = eval { decode_json(<$receipt>) };
            return $record if ref($record) eq 'HASH'
                && ($record->{status} // '') =~ /\A(?:exercised|failed)\z/
                && defined($record->{detail}) && !ref($record->{detail});
        }
    }
    my $result = eval { decode_json($out) };
    my $detail = ref($result) eq 'HASH' && ref($result->{refs}) eq 'HASH' ? $result->{refs}{reason} : undef;
    $detail ||= ($status == (124 << 8) ? 'Startup probe timed out.' : undef);
    $detail ||= (split /\n/,$error)[0];
    return {status=>'not_exercised', detail=>$detail || 'Executor did not reach the supported Copilot SDK boundary.'};
}

1;
