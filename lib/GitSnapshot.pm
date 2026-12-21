package GitSnapshot;
use strict;
use warnings;
use CommandStream ();
use Digest::SHA ();
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use GitWorkspace qw(git);
use POSIX qw(_exit);
use TelosObligations ();

# Read the exact blobs, including files marked export-ignore. Neither
# checkout filters nor archive attributes may change verified bytes.
sub blobs {
    my ($repo,$commit,$dir) = @_;
    my $list = git("--git-dir=$repo",'ls-tree','-rz','--full-tree',$commit);
    my $input = CommandStream::scratch();
    my @files;
    for my $record (split /\0/,$list) {
        my ($mode,$oid,$name) = $record =~ /\A(100644|100755) blob ([a-f0-9]+)\t(.+)\z/s;
        die "Delivery requires regular files. Symlinks and submodules are unsupported.\n"
            unless defined $name && TelosObligations::object_id($oid);
        die "Invalid path in delivery tree\n"
            if grep { !length || /\A(?:\.|\.\.|\.git)\z/i } split m{/},$name,-1;
        print {$input} "$oid\n" or die "Write blob list: $!\n";
        push @files,[$name,$mode,$oid];
    }
    return 0 unless @files;
    seek $input,0,0 or die "Read blob list: $!\n";
    my $pid = open my $stream,'-|';
    die "Cannot read delivery blobs: $!\n" unless defined $pid;
    unless ($pid) {
        open STDIN,'<&',$input or _exit(126);
        exec 'git',"--git-dir=$repo",'cat-file','--batch' or _exit(127);
    }
    for my $entry (@files) {
        my ($name,$mode,$oid) = @$entry;
        my $line = <$stream> // '';
        my ($size) = $line =~ /\A\Q$oid\E blob ([0-9]+)\n\z/ or die "Missing delivery blob $oid\n";
        my $hash = Digest::SHA->new(length($oid)==64 ? 256 : 1);
        $hash->add("blob $size\0");
        my $path = "$dir/$name";
        make_path(dirname($path));
        sysopen my $out,$path,O_WRONLY|O_CREAT|O_EXCL,$mode eq '100755' ? 0700 : 0600
            or die "Create delivery file: $!\n";
        while ($size) {
            my $n = read $stream,my $bytes,$size > 65536 ? 65536 : $size;
            die "Truncated delivery blob\n" unless $n;
            $hash->add($bytes);
            print {$out} $bytes or die "Write delivery: $!\n";
            $size -= $n;
        }
        close $out or die "Close delivery: $!\n";
        die "Incorrect delivery blob\n" unless $hash->hexdigest eq $oid && getc($stream) eq "\n";
    }
    close $stream or die "Cannot read delivery tree\n";
    return scalar @files;
}

sub write_tree {
    my ($repo,$commit,$dir,$checkout) = @_;
    die "Invalid delivery commit\n" unless TelosObligations::object_id($commit);
    local %ENV = %ENV;
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    @ENV{qw(GIT_NO_REPLACE_OBJECTS GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL)}
        = (1,1,'file',1,'/dev/null');
    mkdir $dir,0700 or die "Create delivery directory: $!\n";
    if ($checkout) {
        # An independent shallow repository has no registration, remote,
        # shared index or hard links back to the operator's checkout.
        my $format = length($commit)==64 ? 'sha256' : 'sha1';
        git('init','-q','--template=',"--object-format=$format",$dir);
        my @copy = ('-C',$dir,'-c','core.hooksPath=/dev/null');
        git(@copy,'-c','fetch.fsckObjects=true','fetch','-q','--depth=1','--no-tags',
            '--no-recurse-submodules','--no-write-fetch-head','--',$repo,$commit);
        git(@copy,'update-ref','--no-deref','HEAD',$commit);
        git(@copy,'read-tree',$commit);
        $repo = "$dir/.git";
    }
    return blobs($repo,$commit,$dir);
}

1;
