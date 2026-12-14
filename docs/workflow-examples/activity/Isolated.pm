package Isolated;
use strict;
use warnings;
use File::Copy qw(copy);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp ();
use POSIX ();
use Time::HiRes qw(time);
use Project;

# Linux host profile for this example's standalone Perl programs.
# Only inspect dependencies of the fixed, trusted host binaries.
my @runtime;
sub runtime {
    return @runtime if @runtime;
    my %files;
    for my $bin (qw(/usr/bin/perl /usr/bin/setpriv /usr/bin/prlimit)) {
        $files{$bin} = 1;
        open my $libs,'-|','/usr/bin/ldd',$bin or die $!;
        while (<$libs>) {
            $files{$1} = 1 if m{(?:^|\s)(/\S+)\s+\(};
        }
        close $libs or die "ldd failed for $bin";
    }
    open my $modules,'-|','/usr/bin/perl','-Mstrict','-Mwarnings','-MErrno','-e',
        'print "$_\n" for values %INC' or die $!;
    while (<$modules>) { chomp; $files{$_} = 1 }
    close $modules or die 'cannot locate Perl modules';
    return @runtime = sort keys %files;
}

sub run {
    my ($source,$input) = @_;
    local %ENV = (PATH=>'/usr/bin:/bin',LC_ALL=>'C');
    my $dir = File::Temp->newdir;
    my $root = "$dir/root";
    for my $path (runtime()) {
        make_path(dirname("$root$path"));
        copy($path,"$root$path") or die "copy $path: $!";
        chmod 0555,"$root$path" or die $!;
    }
    save_bytes("$root/program",$source);
    save_bytes("$dir/input",$input);
    my $start = time;
    my $pid = fork() // die $!;
    if (!$pid) {
        open STDIN,'<:raw',"$dir/input" or POSIX::_exit(125);
        open STDOUT,'>:raw',"$dir/output" or POSIX::_exit(125);
        open STDERR,'>:raw',"$dir/error" or POSIX::_exit(125);
        opendir my $fds,'/proc/self/fd' or POSIX::_exit(125);
        my @extra = grep { /^\d+$/ && $_ > 2 } readdir $fds;
        closedir $fds;
        POSIX::close($_) for @extra;
        exec '/usr/bin/timeout','-k','1','5',
            '/usr/bin/unshare','-Urnmpif','--kill-child',"--root=$root",'--wd=/',
            '/usr/bin/prlimit','--nproc=1:1','--cpu=3:3','--as=134217728:134217728',
            '--fsize=1048576:1048576','--core=0:0','--nofile=32:32','--',
            '/usr/bin/setpriv','--no-new-privs','--bounding-set=-all',
            '--landlock-access','fs','--landlock-rule','path-beneath:read-file,execute:/',
            '/usr/bin/perl','/program' or POSIX::_exit(125);
    }
    waitpid($pid,0) == $pid or die $!;
    my $status = $?;
    return {elapsed=>time-$start,status=>$status,output=>read_bytes("$dir/output"),
        error=>read_bytes("$dir/error")};
}

# Run a known probe through the same launcher before accepting any program.
sub probe {
    my ($outside) = @_;
    die 'probe needs an existing external file' unless -f $outside && -r $outside;
    my $result = run(<<'PROBE',"$outside\n");
use strict;
use warnings;
chomp(my $outside = <STDIN>);
die "host file readable" if open my $in,'<',$outside;
die "host file writable" if open my $out,'>>',$outside;
die "root writable" if open my $new,'>','/new';
die "program writable" if open my $source,'>>','/program';
die "environment leaked" if exists $ENV{SERVITOR_CLI};
socket(my $sock,2,2,0) or die "UDP socket: $!";
die "loopback routed" if connect($sock,pack('S n C4 x8',2,9,127,0,0,1));
die "unexpected network error: $!" unless $!{ENETUNREACH};
my $pid = fork;
exit 1 if defined $pid;
die "unexpected fork error: $!" unless $!{EAGAIN};
print "isolated\n";
PROBE
    die "isolation unavailable ($result->{status}): $result->{error}"
        unless !$result->{status} && $result->{output} eq "isolated\n";
    return 1;
}
1;
