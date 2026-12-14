package Reference;
use strict;
use warnings;

# Keep each ID's last timestamp and recount users after each prefix.
sub reference {
    my ($input) = @_;
    my %last;
    my $out = '';
    for my $line (split /\n/,$input) {
        my ($now,$id) = split /\t/,$line,2;
        $last{$id} = $now;
        $out .= (scalar grep { $now - $_ < 60 } values %last)."\n";
    }
    return $out;
}

1;
