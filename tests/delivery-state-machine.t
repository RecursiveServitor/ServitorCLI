#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use Actualization ();
use DeliveryAdmission ();
use WorkflowComposition ();

# Breadth-first exploration gives a shortest reproducing trace on failure.
# Each step models one observation under the project controller lock.
my @ids = qw(left right downstream);
my %edges = (
    running => [qw(done failed recovery_queued reassigning blocked cancelled)],
    reassigning => ['running'],
    failed => ['retry'],
    recovery_queued => ['dispatched'],
    dispatched => ['recovery_running'],
    recovery_running => [qw(recovery_blocked recovery_decision retry done)],
    recovery_blocked => ['recovery_queued'],
    recovery_decision => ['recovery_queued'],
    blocked => ['restored'],
    retry => ['running'],
    restored => ['running'],
);
my %holds_slot = map { $_=>1 } qw(running reassigning dispatched recovery_running);
my %retains = (%holds_slot,map { $_=>1 } qw(failed retry recovery_queued recovery_blocked recovery_decision));
my %needs_slot = map { $_=>1 } qw(retry restored recovery_queued);

# Translate model states to Workflow visits and action observations. Old
# attempts belong to earlier visits and must never affect admission.
sub observe {
    my ($state,$resources) = @_;
    my (@visits,@actions);
    for my $id (@ids) {
        my $phase = $state->{$id};
        my $terminal = $phase eq 'done' || $phase eq 'cancelled';
        my $visit = $terminal || $phase eq 'blocked' ? $phase :
            $phase eq 'pending' ? 'awaiting_inputs' : 'implementing';
        push @visits,{id=>$id,definition=>'fixture',sequence=>2,state=>$visit,terminal=>0+$terminal,
            refs=>{delivery_role=>'work',resources=>encode_json([$resources->{$id}])}};
        my $retry = $phase eq 'retry' || $phase eq 'restored';
        push @actions,{instance=>$id,sequence=>2,retrying=>$retry,restored=>$phase eq 'restored',
            state=>$retry ? 'prepared' : $phase eq 'dispatched' ? 'recovery_queued' : $phase,
            dispatched=>$phase eq 'dispatched'};
        push @actions,{instance=>$id,sequence=>1,state=>'failed'};
    }
    my $snapshot = DeliveryAdmission::snapshot([Actualization::active_children(\@visits)],\@actions);
    my %observed = map { $_->{id}=>Actualization::child_status($_) } @visits;
    return ($snapshot,\%observed,\@visits);
}

sub explore {
    my ($limit,$resources) = @_;
    my $plan = WorkflowComposition::plan([map { +{id=>$_,resources=>[$resources->{$_}],
        priority=>0,requires=>$_ eq 'downstream' ? ['left'] : []} } @ids],sub { $_[0] });
    my @queue = ([{map { $_=>'pending' } @ids},[]]);
    my (%visited,%covered);
    my $count = 0;
    while (@queue) {
        my ($state,$trace) = @{shift @queue};
        next if $visited{join ' ',@$state{@ids}}++;
        my $assert = sub {
            my ($ok,$message) = @_;
            die "$message after ".join(' / ',@$trace)."\n" unless $ok;
        };
        my ($cap,$observed,$visits) = observe($state,$resources);
        my @busy = grep { $holds_slot{$state->{$_}} } @ids;
        $assert->(@busy <= $limit,'worker limit exceeded');
        my %owner;
        for my $id (@ids) {
            my $phase = $state->{$id};
            $covered{$phase}++;
            my $key = $resources->{$id};
            if ($retains{$phase}) {
                $assert->(!exists($owner{$key}),"overlap on $key");
                $owner{$key} = $id;
            }
            $assert->(!!$cap->{workers}{$id} == !!$holds_slot{$phase},"worker accounting for $id");
            $assert->(!!($cap->{owners}{$key} // {})->{$id} == !!$retains{$phase},"claim accounting for $id");
        }
        my $eligible = sub {
            my ($id) = @_;
            my $holder = $owner{$resources->{$id}};
            return @busy < $limit && (!defined($holder) || $holder eq $id);
        };
        my $enqueue = sub {
            my ($id,$next) = @_;
            ++$count;
            push @queue,[{%$state,$id=>$next},[@$trace,"$id=$next"]];
        };
        for my $visit (@$visits) {
            my $id = $visit->{id};
            my $phase = $state->{$id};
            if ($needs_slot{$phase}) {
                my $available = DeliveryAdmission::available($cap,$visit,$limit);
                $assert->(!!$available == !!$eligible->($id),"readmission of $id");
                next unless $available;
            }
            $enqueue->($id,$_) for @{$edges{$phase} // []};
        }

        my $op = WorkflowComposition::decide($plan,$observed,$cap,$limit);
        my $kind = $op->{kind};
        my @ready = grep { $state->{$_} eq 'pending' && $eligible->($_)
            && ($_ ne 'downstream' || $state->{left} eq 'done') } @ids;
        my $cancel = $state->{left} eq 'cancelled' && $state->{downstream} eq 'pending';
        if ($kind eq 'cancel') {
            $assert->($cancel && $op->{item}{id} eq 'downstream','unexpected cancellation');
            $enqueue->('downstream','cancelled');
        } elsif ($kind eq 'dispatch') {
            my $id = $op->{item}{id};
            $assert->(scalar(grep { $_ eq $id } @ready),"premature dispatch of $id");
            $enqueue->($id,'running');
        } else {
            $assert->(!@ready && !$cancel,'eligible operation lost');
            my $open = grep { $_ ne 'done' && $_ ne 'cancelled' } values %$state;
            my $expected = $open ? 'wait' : (grep { $_ eq 'cancelled' } values %$state) ? 'failed' : 'join';
            $assert->($kind eq $expected,"expected $expected, got $kind");
        }
    }
    die "Never exercised $_\n" for grep { !$covered{$_} } keys %edges;
    return (scalar keys %visited,$count);
}

for my $limit (1,2) {
    for my $shared (qw(left downstream)) {
        my %resources = (left=>'db',downstream=>'cache');
        $resources{right} = $resources{$shared};
        my ($states,$steps) = eval { explore($limit,\%resources) };
        if ($@) { fail("limit $limit, right shares with $shared"); diag($@); next }
        pass("limit $limit, right shares with $shared, $states states, $steps transitions");
    }
}
done_testing();
