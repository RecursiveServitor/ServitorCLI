package CommandStream;
use strict;
use warnings;
use File::Temp ();
use POSIX ();

# A read-only sandbox may deny even /tmp. Keep the child process streams
# seekable so large inputs and diagnostics have the same behavior there.
sub scratch {
    my $file = eval { File::Temp->new(TMPDIR => 1) };
    return $file if $file;
    my $error = $@;
    require 'syscall.ph';
    my $name = 'servitor-command';
    my $fd = syscall(&SYS_memfd_create, $name, 1); # MFD_CLOEXEC
    die "$error\nCannot open command memory stream: $!\n" if $fd < 0;
    open my $stream, '+<&=', $fd or do {
        my $why = "$!";
        POSIX::close($fd);
        die "command memory stream: $why\n";
    };
    return $stream;
}

1;
