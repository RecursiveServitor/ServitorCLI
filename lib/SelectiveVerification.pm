package SelectiveVerification;
use strict;
use warnings;
use JSON::PP ();
use RepositoryEvidence ();
use TelosObligations ();

my $json = JSON::PP->new->canonical;

# Each named obligation has one stable scope and one result. Multiple
# independent checks on the same repository get different names.
sub validate {
    my ($rule) = @_;
    my $scopes = $rule->{selective_reverification};
    my %members = map { $_=>1 } @{$rule->{repositories}};
    my %joint = map { $_=>1 } @{$rule->{joint_obligations} // []};
    die "Expected repository scopes for every obligation\n"
        unless ref($scopes) eq 'HASH' && keys(%$scopes) == @{$rule->{obligations}};
    my %covered;
    for my $id (@{$rule->{obligations}}) {
        my $names = RepositoryEvidence::names($scopes->{$id},\%members);
        die "Joint obligation '$id' must include every repository\n"
            if $joint{$id} && @$names != keys %members;
        $covered{$_} = 1 for @$names;
    }
    die "Selective verification must cover every repository\n" if keys(%covered) != keys(%members);
}

sub same { $json->encode($_[0]) eq $json->encode($_[1]) }

# The history locates the last review. Only an applied controller action
# can supply findings. Never search behind a newer, unusable review.
sub previous {
    my ($data,$lookup) = @_;
    my ($edge) = grep { $_->{source} eq $data->{visit} } reverse @{$data->{history}};
    return unless $edge && $lookup && defined $edge->{operation_id};
    my $action = $lookup->($edge->{operation_id});
    return unless $action && $action->{state} eq 'applied' && $action->{id} eq $edge->{operation_id}
        && $action->{instance} eq $data->{instance} && $action->{sequence}+1 == $edge->{sequence};
    my $prior = $action->{data};
    my $check = $prior->{delivery_receipt};
    return unless $check && $check->{kind} eq 'git_repositories'
        && ($check->{status} eq 'repair' || $check->{status} eq 'incomplete')
        && $check->{observations} && $check->{repository_scope}
        && $prior->{visit} eq $data->{visit} && $prior->{policy_digest} eq $data->{policy_digest}
        && same($prior->{initial_refs},$data->{initial_refs})
        && same($prior->{role_binding},$data->{role_binding})
        && same($prior->{transition},$edge)
        && ($prior->{result}{refs}{delivery}//'') eq ($edge->{refs}{delivery}//'')
        && $json->encode($check) eq ($edge->{refs}{delivery}//'')
        && $check->{candidate} eq RepositoryEvidence::candidate($check->{snapshot})
        && same($check->{snapshot}{specification},$data->{delivery_check}{snapshot}{specification});
    return ($check,$action->{id});
}

sub bind {
    my ($data,$lookup) = @_;
    my $rule = $data->{delivery_check};
    my ($check,$action) = previous($data,$lookup);
    my %reuse;
    if ($check) {
        my %origin = map { $_->{index} => $_ } @{$check->{reused} // []};
        my $now = $rule->{snapshot}{repositories};
        my $before = $check->{snapshot}{repositories};
        for my $finding (@{$check->{observations}}) {
            next unless $finding->{outcome} eq 'pass';
            my $index = $finding->{index};
            my $id = $finding->{obligations}[0];
            my $scope = $check->{repository_scope}[$index]{repositories};
            next unless $scope && same($scope,[sort @{$rule->{selective_reverification}{$id}}]);
            next if grep { $now->{$_} ne $before->{$_} } @$scope;
            my $link = $check->{coverage} && $check->{coverage}[$index];
            my $source = $origin{$index} // {action=>$action,candidate=>$check->{candidate},source_index=>$index};
            $reuse{$id} = {source=>{map { $_=>$source->{$_} } qw(action candidate source_index)},
                observation=>{outcome=>'pass',detail=>$finding->{detail},obligations=>[$id],
                    repositories=>$scope,($link ? (entities=>$link->{entities}) : ())}};
        }
    }
    my @required = grep { !$reuse{$_} } @{$rule->{obligations}};
    # A follow-up always needs fresh evidence. No empty verifier approvals.
    if (!@required) { %reuse = (); @required = @{$rule->{obligations}} }
    $rule->{required_obligations} = \@required;
    $rule->{reusable} = \%reuse;
    $data->{prompt} .= ' Run only delivery_check.required_obligations. Return exactly one observation per required ID, with obligations containing only that ID and repositories as declared in delivery_check.selective_reverification. The controller adds delivery_check.reusable findings. Do not repeat them or supply provenance.';
}

# Fresh evidence must stand on its own for all required checks. Append
# controller-bound passes before normal coverage and joint checks run.
sub combine {
    my ($rule,$report) = @_;
    my %required = map { $_=>1 } @{$rule->{required_obligations}};
    die "Expected fresh observations\n" unless ref($report->{observations}) eq 'ARRAY'
        && @{$report->{observations}} && !exists $report->{reused};
    my @all = @{$report->{observations}};
    for my $item (@all) {
        die "Expected one fresh obligation per observation\n" unless ref($item) eq 'HASH'
            && !exists $item->{reused} && ref($item->{obligations}) eq 'ARRAY'
            && @{$item->{obligations}} == 1 && TelosObligations::token($item->{obligations}[0]);
        my $id = $item->{obligations}[0];
        die "Unexpected or repeated obligation '$id'\n" unless delete $required{$id};
        my $names = RepositoryEvidence::names($item->{repositories},$rule->{snapshot}{repositories});
        die "Wrong repository scope for '$id'\n" unless same($names,[sort @{$rule->{selective_reverification}{$id}}]);
    }
    die "Missing fresh observation for ".join(', ',sort keys %required)."\n" if keys %required;
    my @sources;
    for my $id (sort keys %{$rule->{reusable}}) {
        my $bound = $rule->{reusable}{$id};
        push @sources,{index=>scalar @all,%{$bound->{source}}};
        push @all,$bound->{observation};
    }
    return {%$report,observations=>\@all,(@sources ? (reused=>\@sources) : ())};
}

1;
