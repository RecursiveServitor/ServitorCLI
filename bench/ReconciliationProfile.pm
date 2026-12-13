package ReconciliationProfile;
use strict;
use warnings;
use JSON::PP ();
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

# Loaded only by the benchmark's top-level Perl process. Record disjoint
# boundaries so subprocess time includes startup, SQLite and JSON decoding.
my %calls;
my $owner;
sub measure {
    my ($symbol,$label) = @_;
    no strict 'refs';
    no warnings 'redefine';
    my $original = \&{$symbol};
    *{$symbol} = sub {
        my $key = $label // join(' ',@_[0..2]);
        my $start = clock_gettime(CLOCK_MONOTONIC);
        my $list = wantarray;
        my (@rows,$row);
        if ($list) { @rows = $original->(@_) }
        else { $row = $original->(@_) }
        my $entry = $calls{$key} //= {calls=>0,ms=>0};
        ++$entry->{calls};
        $entry->{ms} += 1000*(clock_gettime(CLOCK_MONOTONIC)-$start);
        return $list ? @rows : $row;
    };
}
INIT {
    $owner = $$;
    measure('main::component');
    measure('TelosInterview::rows');
    measure('StateDB::query','controller sqlite');
}
END {
    if (defined($owner) && $$ == $owner) {
        $_->{ms} = 0+sprintf('%.2f',$_->{ms}) for values %calls;
        print STDERR JSON::PP::encode_json(\%calls),"\n";
    }
}
1;
