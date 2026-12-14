package Selection;
use strict;
use warnings;
use Project;
use JSON::PP;
use Fcntl qw(:flock);

# All writers (including the grant issuer) must cooperate on this lock.
sub lock_selection {
    open my $lock,'>>','.servitor/selection.lock' or die $!;
    flock $lock,LOCK_EX or die $!;
    return $lock;
}

sub apply {
    my $lock = lock_selection();
    my $result = commit(@_);
    die $result->{refused} if $result->{refused};
    return $result;
}

sub commit {
    my ($expected,$changes,$decision,$identity) = @_;
    my $path = '.servitor/current.json';
    my $before = decode_json(read_bytes($path));
    return {refused=>'stale selection',current=>$before} unless $before->{revision} == $expected;
    my $grant = !-f '.servitor/selection-grant.json' ? {} : decode_json(read_bytes('.servitor/selection-grant.json'));
    my %next = %{$before->{callers}};
    for my $caller (keys %$changes) {
        my $ref = $changes->{$caller};
        return {refused=>"outside grant: $caller",current=>$before,grant=>$grant}
            unless exists $next{$caller} && defined($ref)
            && grep { $_ eq $ref } @{$grant->{$caller} // []};
        $next{$caller} = $ref;
    }
    my $after = {revision=>$expected+1,callers=>\%next};
    my $receipt = {before=>$before,after=>$after,grant=>$grant,decision=>$decision,%{$identity // {}}};
    my $ref = store_json($receipt);
    save_bytes("$path.tmp",encode_json({%$after,receipt=>$ref}));
    rename "$path.tmp",$path or die $!;
    return $receipt;
}
1;
