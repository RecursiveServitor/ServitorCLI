package Timeline;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use JSON::PP;

my $json = JSON::PP->new->canonical->ascii;
sub digest { 'sha256:'.sha256_hex($json->encode($_[0])) }

# One serial project stream. Partial views can have gaps.
sub ordered {
    my ($events) = @_;
    my %seen;
    for my $event (@$events) {
        my $n = $event->{sequence};
        die 'missing or invalid sequence' unless defined($n) && $n =~ /\A[1-9][0-9]*\z/;
        die "ambiguous sequence $n" if $seen{$n}++;
    }
    return [sort { $a->{sequence} <=> $b->{sequence} } @$events];
}

# G3's driver ran batch then tiny in each of these calls. Only the
# archived shape needs this migration. New observations carry sequence.
sub events {
    my ($record) = @_;
    my ($first,$second) = @{$record->{rounds}};
    my @groups = (['/rounds/0/later',$first->{later},$first->{assumption}]);
    push @groups,['/changed',$record->{changed},$second->{assumption}] if $record->{changed};
    push @groups,['/rounds/1/later',$second->{later},$second->{assumption}] if $second->{later};
    my @events;
    for my $group (@groups) {
        my ($path,$uses,$assumption) = @$group;
        for my $caller (qw(batch tiny)) {
            my $use = $uses->{$caller} or die "missing $path/$caller";
            my $sequence = $record->{ordered_uses} ? $use->{sequence} : 1+@events;
            push @events,{sequence=>$sequence,caller=>$caller,assumption=>$assumption,
                source=>"$path/$caller",observation=>$use,ref=>digest([$sequence,$caller,$assumption,$use])};
        }
    }
    return ordered(\@events);
}

# Only information available before the second decision.
sub reconsider {
    my ($record) = @_;
    my ($first,$second) = @{$record->{rounds}};
    my $prior = {rounds=>[$first,{assumption=>$second->{assumption}}],
        changed=>$record->{changed},ordered_uses=>$record->{ordered_uses}};
    my $facts = {current=>$second->{edit}{before},evaluation=>$record->{evaluation},
        assumption=>$second->{assumption},previous=>{answer=>$first->{answer},edit=>$first->{edit}},
        observations_in_occurrence_order=>events($prior)};
    return $record->{instructions}.$json->encode($facts);
}
1;
