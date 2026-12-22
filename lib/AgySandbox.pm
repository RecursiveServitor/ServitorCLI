package AgySandbox;
use strict;
use warnings;

# Grant only the selected directory trees. A terminal needs both the
# multiplexer and the slave device even for a read-only command.
sub command {
    my ($scratch,$terminal,@writable) = @_;
    my $fs = 'write-file,remove-dir,remove-file,make-char,make-dir,make-reg,make-sock,make-fifo,make-block,make-sym,refer,truncate';
    my @args = ('setpriv','--no-new-privs','--landlock-access',"fs:$fs",
        '--landlock-rule','path-beneath:write-file,truncate:/dev/null');
    if ($terminal) {
        push @args, '--landlock-rule',"path-beneath:write-file:$_" for qw(/dev/ptmx /dev/pts);
    }
    for my $dir ($scratch,"$ENV{HOME}/.gemini",@writable) {
        die "Expected a private agy directory: $dir\n" unless -d $dir && !-l $dir;
        push @args, '--landlock-rule',"path-beneath:$fs:$dir";
    }
    return @args;
}
1;
