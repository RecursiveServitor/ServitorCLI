package ExecutionCapabilities;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp ();
use JSON::PP;
use ExecutorProfiles ();

sub validate {
    my ($list) = @_;
    my %seen;
    die "Expected distinct execution capabilities (git_commit, browser)\n"
        unless ref($list) eq 'ARRAY' && @$list && !grep {
            !defined($_) || ref($_) || !/\A(?:git_commit|browser)\z/ || $seen{$_}++
        } @$list;
}

# Work backwards from Git verification or a retained job. The first provider
# submitting a candidate needs Git. A later tester may just forward its ID.
sub annotate {
    my ($policy,$definition) = @_;
    my $stages = $policy->{states};
    my (%sources,%forwarded,@pending);
    for my $name (keys %$stages) {
        my $stage = $stages->{$name};
        delete $stage->{retained_candidate};
        push @pending,$name if ($stage->{delivery_check} && ($stage->{delivery_check}{kind}//'') eq 'git_commit')
            || ($stage->{job} && ($stage->{job}{source}//'') eq 'retained');
    }
    return unless @pending;
    return unless ref($definition->{transitions}) eq 'ARRAY';
    for my $edge (@{$definition->{transitions}}) {
        next unless ref($edge) eq 'HASH' && ref($edge->{requires}) eq 'ARRAY';
        next unless grep { $_ eq 'candidate' } @{$edge->{requires} // []};
        my $source = $stages->{$edge->{from}} or next;
        if ($source->{delivery_check} || $source->{job}) {
            $forwarded{$edge->{to}} = 1;
            next;
        }
        push @{$sources{$edge->{to}}},$edge->{from};
    }
    # A repair can send the previous candidate back into the writer.
    # This edge does not make the diagnostician the original producer.
    for my $target (keys %sources) {
        @{$sources{$target}} = grep {
            !($forwarded{$_} && $stages->{$_}{recovery} && $stages->{$_}{recovery}{read_only})
        } @{$sources{$target}};
    }
    my %seen;
    while (@pending) {
        my $target = shift @pending;
        next if $seen{$target}++;
        for my $name (@{$sources{$target} // []}) {
            if ($name eq $definition->{initial} || !@{$sources{$name} // []}) {
                $stages->{$name}{retained_candidate} = 1 if $stages->{$name}{executor_profile};
            } else {
                push @pending,$name;
            }
        }
    }
}

# Exercise only the local sandbox, with no model calls. Use a private empty
# repository with no copied content, Git hooks, remotes or inherited index.
sub probe_git {
    my ($write,$name) = @_;
    $name //= 'codex';
    return "$name needs an explicit Git grant" if $name =~ /^(?:agy|verda)$/ && !$write;
    require WorkflowCheck;
    local %ENV = %ENV;
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    @ENV{qw(GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_TERMINAL_PROMPT)} = ('/dev/null','/dev/null',0);
    my $scratch = File::Temp->newdir();
    my $dir = abs_path("$scratch");
    WorkflowCheck::git('init','-q','--template=','--initial-branch=probe','--',$dir);
    # Only the scratch checkout needs writes. Avoid temporary mount points
    # in shared directories while other Projects are discovering their root.
    my @mode = ('-c','sandbox_workspace_write.exclude_slash_tmp=true',
        '-c','sandbox_workspace_write.exclude_tmpdir_env_var=true');
    push @mode,'-c','sandbox_mode="workspace-write"','-c',
        'sandbox_workspace_write.writable_roots='.encode_json(["$dir/.git"]) if $write;
    my @sandbox = ('codex','sandbox',@mode,'--');
    my $tmp;
    if ($name eq 'agy' || $name eq 'verda') {
        require AgySandbox;
        $tmp = File::Temp->newdir();
        @sandbox = eval { $name eq 'verda' ? AgySandbox::verda("$tmp",$dir) : AgySandbox::command("$tmp",1,$dir) };
        return $@ if $@;
    }
    my ($status) = WorkflowCheck::command('', 'timeout','-k','1','5','env','-C',$dir,
        @sandbox,'/bin/sh','-ec',q{
            test "$PWD" = "$1"
            printf probe > probe
            git add -- probe
            git -c user.name=Servitor -c user.email=probe@example.invalid commit -qm probe
        },'probe',$dir);
    return "$name sandbox probe timed out" if $status == 124 << 8;
    return "$name could not retain a disposable Git commit" if $status;
    my ($read,$body) = WorkflowCheck::command('','git','-C',$dir,'show','refs/heads/probe:probe');
    return $read || $body ne 'probe' ? "$name sandbox did not retain the probe commit" : '';
}

sub writable_checkout {
    my ($root) = @_;
    return 0 unless -d "$root/.git" && !-l "$root/.git" && -w $root && -w "$root/.git";
    require WorkflowCheck;
    local %ENV = %ENV;
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    my ($status,$top) = WorkflowCheck::command('','git','-C',$root,'rev-parse','--show-toplevel');
    return !$status && $top eq "$root\n";
}

sub assess {
    my ($catalog,$stage,$routes) = @_;
    my %needs = map { $_=>1 } @{$stage->{requires_capabilities} // []};
    my $explicit_git = $needs{git_commit};
    $needs{git_commit} = 1 if $stage->{retained_candidate};
    my (@eligible,@report);
    for my $candidate (@$routes) {
        my %route = %$candidate;
        my $name = $route{provider};
        my $bundled = $name =~ /\A(?:codex|agy|verda)\z/ && !-x "$catalog->{root}/.servitor/providers/$name";
        my $write = delete $route{git_write};
        my $claims = delete $route{capabilities};
        my %claims = map { $_=>1 } @{$claims // []};
        my (@errors,%checks);
        if (exists $catalog->{installed}{$name} && !$catalog->{installed}{$name}) {
            push @errors,'provider is unavailable';
        } elsif ($needs{git_commit}) {
            if ($stage->{delivery_check} || ($stage->{recovery} && $stage->{recovery}{read_only})) {
                push @errors,'a read-only stage cannot retain a Git commit';
            } elsif ($bundled) {
                unless ($catalog->{writable_checkout} //= writable_checkout($catalog->{root})) {
                    push @errors,'Git delivery needs a writable Project checkout with its own .git directory';
                } else {
                    my $failure = $catalog->{git_probes}{$name}{0+!!$write} //= probe_git($write,$name);
                    if (length $failure) {
                        push @errors,$failure.($write ? ". Check Git and $name sandbox support"
                            : '. To authorize this Project route set git_write to true in .servitor/executors.json');
                    } else {
                        $route{git_write} = JSON::PP::true if $write;
                        $checks{git_commit} = 'exercised';
                    }
                }
            } elsif ($claims{git_commit}) {
                $checks{git_commit} = 'declared';
            } elsif ($explicit_git || $claims || $write) {
                push @errors,'use a provider with declared git_commit capability';
            } else {
                # Existing custom adapters have no common local probe protocol.
                $checks{git_commit} = 'unverified';
            }
        }
        if ($needs{browser}) {
            if ($claims{browser}) { $checks{browser} = 'declared' }
            else { push @errors,'browser unavailable. Use an operator-granted named check or a browser-capable adapter' }
        }
        push @eligible,\%route unless @errors;
        push @report,{provider=>$name,checks=>\%checks,errors=>\@errors};
    }
    return (\@eligible,\@report);
}

sub failure {
    my ($stage,$report) = @_;
    return "$stage: ".join(' | ',map { "$_->{provider}: ".join(', ',@{$_->{errors}}) } @$report);
}

# Check the entire delivery before its first visit. Later visits re-resolve
# their own profile. Only eligible alternatives enter the pinned dispatch plan.
sub preflight {
    my ($policy,$instance,$definition) = @_;
    # Older pinned policies carry the inferred flags. Recompute only
    # derived data on a copy using the original definition revision.
    if ($definition && grep { $_->{retained_candidate} && $_->{recovery} && $_->{recovery}{read_only} }
            values %{$policy->{states}}) {
        my $states = $policy->{states};
        $policy = {%$policy, states=>{map { $_=>{%{$states->{$_}}} } keys %$states}};
        annotate($policy,$definition->());
    }
    my $catalog;
    my $current = $instance->{state};
    my $binding;
    for my $visit (sort keys %{$policy->{states}}) {
        next if $instance->{sequence} && $visit ne $current;
        my $stage = $policy->{states}{$visit};
        next unless $stage->{requires_capabilities} || $stage->{retained_candidate};
        $catalog //= ExecutorProfiles::catalog();
        my $profile = $stage->{executor_profile};
        my ($routes,$blocked) = ExecutorProfiles::inspect($catalog,$profile,1);
        my ($eligible,$report) = assess($catalog,$stage,$routes);
        die failure("$visit ($profile)",$report)."\n" unless @$eligible;
        $binding = ExecutorProfiles::binding($profile,$eligible,$blocked) if $visit eq $current;
    }
    return $binding;
}

1;
