package Search;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT = qw(search verify);

# Small directed networks with positive costs. A* expects a consistent
# estimate. Keep the actual expansion order as evidence of search work.
sub search {
    my ($net,$start,$method) = @_;
    my ($edges,$h,$goal) = @$net{qw(edges estimate goal)};
    my %cost = ($start=>0);
    my %open = ($start=>1);
    my (%via,%closed,@expanded);
    my $score = sub {
        my ($node) = @_;
        return $cost{$node} if $method eq 'dijkstra';
        return $cost{$node} + $h->{$node} if $method eq 'astar';
        return $h->{$node} if $method eq 'greedy';
        die "unknown method";
    };
    while (%open) {
        my ($u) = sort { $score->($a) <=> $score->($b) || $a cmp $b } keys %open;
        delete $open{$u};
        $closed{$u} = 1;
        push @expanded,$u;
        if ($u eq $goal) {
            my @path = ($u);
            unshift @path,$via{$path[0]} while $path[0] ne $start;
            return {method=>$method,path=>\@path,cost=>$cost{$u},expanded=>\@expanded};
        }
        for my $v (sort keys %{$edges->{$u}}) {
            next if $closed{$v};
            my $new = $cost{$u} + $edges->{$u}{$v};
            next if exists $cost{$v} && $cost{$v} <= $new;
            $cost{$v} = $new;
            $via{$v} = $u;
            $open{$v} = 1;
        }
    }
    die "unreachable destination";
}

# Recompute the walk, then derive the optimum by Bellman-Ford relaxation.
# No dependence on the search's queue order, estimate or preferred path.
sub verify {
    my ($net,$start,$route) = @_;
    my ($edges,$goal) = @$net{qw(edges goal)};
    my @path = @{$route->{path}};
    return 0 unless @path && $path[0] eq $start && $path[-1] eq $goal;
    my $sum = 0;
    for my $i (1..$#path) {
        my $weight = $edges->{$path[$i-1]}{$path[$i]};
        return 0 unless defined $weight;
        $sum += $weight;
    }
    return 0 unless $sum == $route->{cost};
    my %best = ($start=>0);
    for (1..(keys(%$edges)-1)) {
        for my $u (keys %$edges) {
            next unless exists $best{$u};
            for my $v (keys %{$edges->{$u}}) {
                my $candidate = $best{$u} + $edges->{$u}{$v};
                $best{$v} = $candidate if !exists $best{$v} || $candidate < $best{$v};
            }
        }
    }
    return defined $best{$goal} && $sum == $best{$goal} ? 1 : 0;
}
1;
