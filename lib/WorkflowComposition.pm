package WorkflowComposition;
use strict;
use warnings;

sub token {
    defined $_[0] && !ref($_[0]) && $_[0] =~ /\A[a-zA-Z0-9][a-zA-Z0-9_.-]{0,99}\z/
}

sub by_priority { $b->{priority} <=> $a->{priority} || $a->{id} cmp $b->{id} }

# Bind logical names once, before any child exists. The caller supplies the
# deterministic naming convention and persists the resulting ordered items.
sub plan {
    my ($items,$bind) = @_;
    die "Expected a list of plan items\n" unless ref($items) eq 'ARRAY';
    my (%items,%bound);
    for my $item (@$items) {
        die "Invalid plan item ID or duplicate ID\n" unless ref($item) eq 'HASH'
            && token($item->{id}) && !$items{$item->{id}};
        my $id = $item->{id};
        die "Invalid priority for plan item $id\n" unless defined($item->{priority})
            && !ref($item->{priority}) && $item->{priority} =~ /\A-?[0-9]{1,6}\z/;
        for my $field (qw(requires resources)) {
            my %seen;
            die "Invalid $field list\n" unless ref($item->{$field}) eq 'ARRAY'
                && !grep { !token($_) || $seen{$_}++ } @{$item->{$field}};
        }
        my $instance = $bind->($id);
        die "Invalid or duplicate child instance for $id\n" unless token($instance) && !$bound{$instance}++;
        $items{$id} = {%$item,instance=>$instance};
    }
    # Keep whole ready layers together. Durable join order must survive replay.
    my (@order,%seen);
    while (@order < keys %items) {
        my @ready = sort by_priority
            grep { !$seen{$_->{id}} && !grep { !$seen{$_} } @{$_->{requires}} } values %items;
        die "Unknown or cyclic dependency in plan\n" unless @ready;
        push @order,@ready;
        $seen{$_->{id}}=1 for @ready;
    }
    return \@order;
}

sub materialize {
    my ($items,$existing) = @_;
    my %instance = map { $_->{id}=>$_->{instance} } @$items;
    for my $item (@$items) {
        next if exists $existing->{$item->{instance}};
        return {kind=>'create',item=>$item,dependencies=>[map { $instance{$_} } @{$item->{requires}}]};
    }
    return {kind=>'activate'};
}

sub available {
    my ($snapshot,$id,$resources,$parallel) = @_;
    die "Missing composition capacity snapshot\n" unless ref($snapshot) eq 'HASH'
        && ref($snapshot->{workers}) eq 'HASH' && ref($snapshot->{owners}) eq 'HASH';
    my $workers = $snapshot->{workers};
    return 0 if !$workers->{$id} && keys(%$workers) >= $parallel;
    for my $resource (@$resources) {
        my $owners = $snapshot->{owners}{$resource} // {};
        return 0 if grep { $_ ne $id } keys %$owners;
    }
    return 1;
}

# Observations are keyed by pinned child instance. Only the adapter knows what
# constitutes a successful result. Return one proposal without mutating inputs.
sub decide {
    my ($items,$observed,$capacity,$parallel) = @_;
    die "Invalid worker limit\n" unless defined($parallel) && $parallel =~ /\A[1-9][0-9]*\z/;
    return {kind=>'empty'} unless @$items;
    my (%by_id,@failed,@children);
    my $waiting = 0;
    for my $item (@$items) {
        my $id = $item->{instance};
        my $status = $observed->{$id} // die "Missing child instance $id\n";
        die "Invalid child status for $id\n" unless $status =~ /\A(?:pending|active|succeeded|cancelled|failed)\z/;
        $by_id{$item->{id}} = $id;
        push @children,$id;
        push @failed,$id if $status eq 'cancelled' || $status eq 'failed';
        $waiting = 1 if $status eq 'active';
    }
    for my $item (sort by_priority @$items) {
        my $id = $item->{instance};
        next unless $observed->{$id} eq 'pending';
        my @inputs = map { $by_id{$_} // die "Missing plan dependency $_\n" } @{$item->{requires}};
        return {kind=>'cancel',item=>$item} if grep { $observed->{$_} eq 'cancelled' } @inputs;
        next if grep { $observed->{$_} ne 'succeeded' } @inputs;
        unless (available($capacity,$id,$item->{resources},$parallel)) {
            $waiting = 1;
            next;
        }
        return {kind=>'dispatch',item=>$item,inputs=>\@inputs};
    }
    # In a validated DAG, if nothing is active or ready (including work
    # waiting for capacity), remaining pending items depend on terminal failures.
    return {kind=>'wait'} if $waiting;
    return {kind=>'failed',children=>\@failed} if @failed;
    die "Cannot join incomplete composition\n" if grep { $observed->{$_} ne 'succeeded' } @children;
    return {kind=>'join',children=>\@children};
}

1;
