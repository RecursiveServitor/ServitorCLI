package WorkflowPublication;
use strict;
use warnings;

# Only the references emitted by the receipt can satisfy the outgoing edge.
# A null mapping retains the result without advancing the workflow.
sub requirements {
    my ($outcomes,$kind,$edges) = @_;
    my ($label,@provided) = $kind eq 'published'
        ? qw(Effect candidate release)
        : qw(Publication candidate integrated_commit target_revision verification);
    die "$label requires a mapping for $kind\n" unless exists $outcomes->{$kind};
    my $name = $outcomes->{$kind} // return [];
    my ($edge) = grep { $_->{name} eq $name } @$edges;
    my %available = map { $_=>1 } @provided;
    die "$label outcome cannot advance the current visit\n"
        unless $edge && !grep { !$available{$_} } @{$edge->{requires}};
    return $edge->{requires};
}

sub effect {
    my ($config,$data,$initial,$history) = @_;
    my $refs = $data->{refs};
    my $candidate = $refs->{candidate};
    die "Effect requires candidate and published outcome\n"
        unless length($candidate // '') && exists $data->{outcomes}{published};
    my $incoming = @$history ? $history->[-1]{refs} : $initial;
    die "Effect requires a candidate on the incoming transition\n" unless ($incoming->{candidate} // '') eq $candidate;
    my $intent = {%$config,operation_id=>$data->{launch_id},candidate=>$candidate,precondition=>'absent_or_same',
        basis=>@$history ? [$history->[-1]{operation_id}] : [],policy=>$data->{policy_digest}};
    if (my $inputs = $config->{inputs}) {
        my %bound;
        for my $name (sort keys %$inputs) {
            $bound{$name} = $refs->{$inputs->{$name}} // die "Missing effect input '$name'\n";
        }
        for my $name (sort keys %{$config->{optional_inputs} // {}}) {
            die "Duplicate effect input '$name'\n" if exists $inputs->{$name};
            my $ref = $config->{optional_inputs}{$name};
            $bound{$name} = $refs->{$ref} if exists $refs->{$ref};
        }
        @{$intent}{qw(inputs instance visit)} = (\%bound,$data->{instance},$data->{sequence});
    }
    return $intent;
}

sub evidence {
    my ($history,$candidate) = @_;
    my @earlier = reverse @$history;
    # A retry of the same candidate preserves the original review and test evidence.
    shift @earlier while @earlier && $earlier[0]{source} eq 'integrating'
        && $earlier[0]{destination} eq 'integrating' && ($earlier[0]{refs}{candidate} // '') eq $candidate;
    my $review = shift @earlier;
    my ($test) = grep { $_->{destination} eq 'reviewing' } @earlier;
    die "Publication requires test and review evidence for this candidate\n"
        unless $review && $review->{source} eq 'reviewing' && $review->{destination} eq 'integrating' && ($review->{refs}{candidate} // '') eq $candidate
            && $review->{refs}{verdict} && $test && ($test->{refs}{candidate} // '') eq $candidate && $test->{refs}{report};
    return [$test,$review];
}

sub git_intent {
    my ($ref,$data,$dispatch,$edges,$records,$head) = @_;
    my ($refs,$work) = @$data{qw(refs work)};
    my $candidate = $refs->{candidate};
    for my $edge (@$edges) {
        my $old = $records->{$edge->{operation_id}} // {};
        my $binding = $old->{decision};
        if ($binding) {
            die "Evidence belongs to a different subject or work revision\n"
                unless $binding->{subject} eq $candidate && ($binding->{work} // '') eq ($refs->{work} // '');
        } elsif ($work) {
            # Older controller actions already captured pinned work, result and evidence.
            die "Work-bound admission requires recorded evidence for this revision; repeat test and review\n"
                unless ($old->{work}{ref} // '') eq $work->{ref} && ($old->{result}{refs}{candidate} // '') eq $candidate
                    && defined $old->{evidence};
        }
    }
    die "Cannot read integration target $ref\n" unless defined $head;
    die "Actualization target advanced since the planning snapshot\n"
        if exists $dispatch->{publication_base} && $head ne $dispatch->{publication_base};
    return {ref=>$ref,expected=>$head,candidate=>$candidate,verification=>$edges->[0]{refs}{report},
        basis=>[map { $_->{operation_id} } @$edges]};
}

sub effect_matches {
    my ($intent,$receipt) = @_;
    return ref($receipt) eq 'HASH' && ($receipt->{state} // '') eq 'present'
        && ($receipt->{target} // '') eq $intent->{target}
        && ($receipt->{candidate} // '') eq $intent->{candidate} && length($receipt->{release} // '');
}

1;
