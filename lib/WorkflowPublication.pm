package WorkflowPublication;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);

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

sub input_value {
    my ($ref,$initial,$refs) = @_;
    return $initial->{$1} if $ref =~ /\Ainitial\.(.+)\z/;
    return $refs->{$ref};
}

# Bind the actual effect bytes to the resolved operator decision that
# entered this visit. A matching candidate ref alone is insufficient.
sub approval {
    my ($intent,$decisions) = @_;
    my $body = $intent->{inputs}{$intent->{approved_input}};
    my $digest = 'sha256:' . sha256_hex(encode_utf8($body));
    die "Effect input differs from reviewed candidate\n" unless $intent->{candidate} eq $digest;
    for my $d (@$decisions) {
        next unless $d->{kind} eq 'transition' && $d->{status} eq 'resolved'
            && $d->{instance} eq $intent->{instance} && $d->{visit}+1 == $intent->{visit}
            && $d->{operation_id} eq $intent->{basis}[0]
            && ($d->{request}{preview}//'') eq $body && ($d->{response}{subject}//'') eq $digest;
        return $d->{id} if grep { $_->{id} eq $d->{response}{choice} && ($_->{bind_subject}//'') eq 'candidate' }
            @{$d->{request}{choices}};
    }
    die "Effect requires operator approval of the exact preview on the preceding visit\n";
}

sub effect {
    my ($config,$data,$initial,$history,$decisions) = @_;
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
            $bound{$name} = input_value($inputs->{$name},$initial,$refs) // die "Missing effect input '$name'\n";
        }
        for my $name (sort keys %{$config->{optional_inputs} // {}}) {
            die "Duplicate effect input '$name'\n" if exists $inputs->{$name};
            my $ref = $config->{optional_inputs}{$name};
            my $value = input_value($ref,$initial,$refs);
            $bound{$name} = $value if defined $value;
        }
        @{$intent}{qw(inputs instance visit)} = (\%bound,$data->{instance},$data->{sequence});
    }
    $intent->{approval} = approval($intent,$decisions) if exists $config->{approved_input};
    return $intent;
}

# A project can delegate the meaning of verification to the producer on
# the incoming edge. Never take its answer from accumulated visit refs.
sub evidence {
    my ($history,$candidate,$field) = @_;
    if (defined $field) {
        my $edge = $history->[-1];
        die "Publication requires '$field' on the incoming transition for this candidate\n"
            unless $edge && ($edge->{refs}{candidate} // '') eq $candidate
                && length($edge->{refs}{$field} // '');
        return {edges=>[$edge],verification=>$edge->{refs}{$field},field=>$field};
    }

    # The original policy expects a report followed by a verdict. Retries
    # stay at the publication visit and retain the same candidate.
    my @earlier = reverse @$history;
    shift @earlier while @earlier && $earlier[0]{source} eq $earlier[0]{destination}
        && ($earlier[0]{refs}{candidate} // '') eq $candidate;
    my ($review,$test) = @earlier;
    die "Publication requires test and review evidence for this candidate\n"
        unless $review && $test && $test->{destination} eq $review->{source}
            && ($review->{refs}{candidate} // '') eq $candidate && $review->{refs}{verdict}
            && ($test->{refs}{candidate} // '') eq $candidate && $test->{refs}{report};
    return {edges=>[$test,$review],verification=>$test->{refs}{report}};
}

sub git_intent {
    my ($ref,$data,$dispatch,$basis,$records,$head) = @_;
    my $edges = $basis->{edges};
    my ($refs,$work) = @$data{qw(refs work)};
    my $candidate = $refs->{candidate};
    for my $edge (@$edges) {
        my $old = $records->{$edge->{operation_id}} // {};
        my $binding = $old->{decision};
        if (defined(my $field = $basis->{field})) {
            die "Publication requires a recorded result from the pinned workflow\n"
                unless $binding && ($binding->{policy} // '') eq $data->{policy_digest}
                    && defined($old->{sequence}) && $old->{sequence} == $edge->{expected}
                    && ($old->{edge} // '') eq $edge->{name}
                    && ($old->{result}{refs}{$field} // '') eq $basis->{verification};
        }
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
    return {ref=>$ref,expected=>$head,candidate=>$candidate,verification=>$basis->{verification},
        basis=>[map { $_->{operation_id} } @$edges]};
}

sub effect_matches {
    my ($intent,$receipt) = @_;
    return ref($receipt) eq 'HASH' && ($receipt->{state} // '') eq 'present'
        && ($receipt->{target} // '') eq $intent->{target}
        && ($receipt->{candidate} // '') eq $intent->{candidate} && length($receipt->{release} // '');
}

1;
