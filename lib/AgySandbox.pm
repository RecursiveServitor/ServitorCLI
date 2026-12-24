package AgySandbox;
use strict;
use warnings;

# Grant only the selected directory trees. A terminal needs both the
# multiplexer and the slave device even for a read-only command.
sub command {
    my ($scratch,$terminal,@roots) = @_;
    return rules($scratch,$terminal,"$ENV{HOME}/.gemini",@roots);
}

sub verda {
    my ($scratch,@roots) = @_;
    return rules($scratch,1,@roots);
}

sub rules {
    my ($scratch,$terminal,@writable) = @_;
    my $fs = 'write-file,remove-dir,remove-file,make-char,make-dir,make-reg,make-sock,make-fifo,make-block,make-sym,refer,truncate';
    my @args = ('setpriv','--no-new-privs','--landlock-access',"fs:$fs",
        '--landlock-rule','path-beneath:write-file,truncate:/dev/null');
    if ($terminal) {
        push @args, '--landlock-rule',"path-beneath:write-file:$_" for qw(/dev/ptmx /dev/pts);
    }
    for my $dir ($scratch,@writable) {
        die "Expected a private sandbox directory: $dir\n" unless -d $dir && !-l $dir;
        push @args, '--landlock-rule',"path-beneath:$fs:$dir";
    }
    return @args;
}
1;
