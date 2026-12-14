package Selection;
use strict;
use warnings;
use Project;
use JSON::PP;
use Fcntl qw(:flock);

# All writers (including the grant issuer) must cooperate on this lock.
sub apply {
    my ($expected,$changes,$decision) = @_;
    open my $lock,'>>','.servitor/selection.lock' or die $!;
    flock $lock,LOCK_EX or die $!;
    my $path = '.servitor/current.json';
    my $before = decode_json(read_bytes($path));
    die 'stale selection' unless $before->{revision} == $expected;
    my $grant = decode_json(read_bytes('.servitor/selection-grant.json'));
    my %next = %{$before->{callers}};
    for my $caller (keys %$changes) {
        my $ref = $changes->{$caller};
        die "outside grant: $caller" unless exists $next{$caller} && defined($ref)
            && grep { $_ eq $ref } @{$grant->{$caller} // []};
        $next{$caller} = $ref;
    }
    my $after = {revision=>$expected+1,callers=>\%next};
    my $receipt = {before=>$before,after=>$after,grant=>$grant,decision=>$decision};
    my $ref = store_json($receipt);
    save_bytes("$path.tmp",encode_json({%$after,receipt=>$ref}));
    rename "$path.tmp",$path or die $!;
    return $receipt;
}
1;
