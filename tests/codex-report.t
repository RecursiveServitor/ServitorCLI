#!/usr/bin/env perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;

my $root = "$FindBin::Bin/..";
for my $provider (qw(codex agy)) {
subtest $provider => sub {
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local %ENV = (PATH=>"$dir:/usr/bin:/bin",HOME=>$dir,XDG_STATE_HOME=>"$dir/state",
    SERVITOR_CLI=>"$root/bin/servitor",SERVITOR_ATTEMPT_ID=>'fixture',SERVITOR_RECORDER=>'/bin/true',
    SERVITOR_EXECUTOR_SCOPE=>'dir:project',SERVITOR_RESULT_CONTRACT=>"$dir/contract",
    SERVITOR_RESULT_FILE=>"$dir/spool/result",SERVITOR_TEST_RUN_DIR=>"$dir/inherited");
make_path("$dir/checkout/.git","$dir/spool","$dir/.gemini");
if ($provider eq 'agy') {
    plan skip_all=>'requires setpriv with Landlock'
        if system('setpriv','--no-new-privs','--landlock-access','fs:write-file,truncate','true');
}
chdir "$dir/checkout" or die $!;
sub write_file {
    my ($path,$bytes) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $bytes;
    close $fh or die $!;
}
sub read_file {
    open my $fh,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fh>;
}

# The CLI double exercises the real adapter, put/get helpers and wire format.
write_file("$dir/$provider",<<'CODEX');
#!/usr/bin/env perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use POSIX qw(mkfifo);
my $mode = $ENV{MODE};
my ($wire) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
my @roots = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--add-dir' } 0..$#ARGV;
my $stage = $ENV{SERVITOR_TEST_RUN_DIR};
my $cli = $ENV{SERVITOR_CLI};
sub answer {
    my ($outcome,$refs) = @_;
    unless ($wire) {
        print encode_json({event=>'result',result=>{status=>'SUCCESS',
            structured_output=>{result=>{$outcome=>{refs=>$refs,extra_refs=>[]}}}}}),"\n";
        exit 0;
    }
    open my $fh,'>',$wire or die $!;
    print {$fh} encode_json({result=>{$outcome=>{refs=>$refs,extra_refs=>[]}}});
    close $fh or die $!;
    exit 0;
}
if ($mode =~ /^(review|recovery|ordinary|no_grant)$/) {
    die "Leaked staging directory" if defined $stage;
    if (!$wire && $mode ne 'ordinary') {
        die "Unexpected checkout write" if open my $f,'>','unexpected';
    }
    die "Unexpected write grant" if $wire && @roots != ($mode eq 'ordinary' ? 1 : 0);
    answer('other',{});
}
if ($wire) {
    die "Wrong writable roots" unless @roots == 2 && grep({ $_ eq "$ENV{HOME}/checkout/.git" } @roots)
        && grep({ $_ eq $stage } @roots);
} else {
    die "Unexpected spool write" if open my $f,'>',"$stage/../unexpected";
}
die "Wrong stage" unless $stage =~ m{^\Q$ENV{HOME}\E/spool/test-run-\w+$};
die "Wrong mode" unless ((stat $stage)[2] & 0777) == 0700;
sub store {
    my ($text) = @_;
    open my $scratch,'>:raw','scratch' or die $!;
    print {$scratch} $text;
    close $scratch or die $!;
    open STDIN,'<:raw','scratch' or die $!;
    open my $fh,'-|',$cli,qw(executor put) or die $!;
    my $receipt = decode_json(<$fh>);
    close $fh or die 'put';
    unlink 'scratch' or die $!;
    die unless $receipt->{bytes} == length($text) && $receipt->{ref} eq 'sha256:'.sha256_hex($text);
    return $receipt->{ref};
}
store("unused:$mode");
my $bytes = $mode eq 'large' ? pack('C*',0..255) x 32768 : "test:$mode";
my $ref = store($bytes);
die unless store($bytes) eq $ref;
open my $pipe,'-|',$cli,qw(executor get),$ref or die $!;
die unless do {local $/; <$pipe>} eq $bytes;
close $pipe or die 'get';
my $file = "$stage/".sha256_hex($bytes);
die "No staged report" unless -f $file;
exit 7 if $mode eq 'failed';
answer('other',{test_run=>$ref}) if $mode eq 'unselected';
answer('submitted',{test_run=>'inline text'}) if $mode eq 'inline';
if ($mode eq 'corrupt') {
    open my $fh,'>',$file or die $!;
    print {$fh} 'corrupted';
    close $fh or die $!;
} elsif ($mode eq 'symlink') {
    rename $file,"$stage/content" or die $!;
    symlink 'content',$file or die $!;
} elsif ($mode eq 'hardlink') {
    link $file,"$stage/other" or die $!;
} elsif ($mode eq 'fifo') {
    unlink $file or die $!;
    mkfifo($file,0600) or die $!;
}
answer('submitted',{test_run=>$ref});
CODEX
chmod 0700,"$dir/$provider" or die $!;
my $store = "$dir/state/servitor/servitor/".sha256_hex('dir:project').'/artifacts';
my $payload = pack('C*',0..255) x 32768;
my $digest = sha256_hex($payload);
for my $mode (qw(review recovery no_grant ordinary unselected inline failed corrupt symlink hardlink fifo large large)) {
    local $ENV{MODE} = $mode;
    local $ENV{SERVITOR_EXECUTOR_ROUTE} = encode_json({git_write=>$mode ne 'no_grant' ? JSON::PP::true : JSON::PP::false});
    local $ENV{SERVITOR_READ_ONLY} = $mode eq 'review' ? 1 : 0;
    local $ENV{SERVITOR_RECOVERY} = $mode eq 'recovery' ? 1 : 0;
    write_file("$dir/contract",encode_json({other=>[],submitted=>$mode eq 'ordinary' ? [] : ['test_run']}));
    unlink "$dir/spool/result" if -e "$dir/spool/result";
    my @command = $provider eq 'agy' ? ("$root/providers/agy",'test') : ("$root/lib/codex-session",'exec','-');
    my $status = system('timeout','12',@command);
    my $reject = $mode =~ /^(failed|corrupt|symlink|hardlink|fifo)$/;
    ok($reject ? ($status != 0 && $status != 124*256) : $status == 0,"$mode adapter exit") or diag $status;
    is(-f "$dir/spool/result" ? 1 : 0,$reject ? 0 : 1,"$mode result publication");
    is_deeply([glob "$dir/spool/test-run-*"],[],"$mode staging cleaned");
    is_deeply([glob "$store/*"],$mode eq 'large' ? ["$store/$digest"] : [],"$mode only selected content persisted");
    if ($mode eq 'large') {
        is(decode_json(read_file("$dir/spool/result"))->{refs}{test_run},"sha256:$digest",'small result cites digest');
        ok(read_file("$store/$digest") eq $payload,'binary payload survives scratch cleanup');
    }
}
chdir '/' or die $!;
};
}
done_testing;
