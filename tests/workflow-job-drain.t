#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowJob ();
use Test::More;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use Time::HiRes qw(time sleep);

# A reusable worker keeps fd 3 even when stdout and stderr point elsewhere.
my $worker = <<'CHILD';
use POSIX qw(_exit);
use Time::HiRes qw(sleep);
my ($dir,$mode) = @ARGV;
syswrite STDOUT,"foreground\n";
my $pid=fork // die $!;
if (!$pid) {
    open my $inherited,'>&',\*STDOUT or die $!;
    open STDOUT,'>','/dev/null' or die $!;
    open STDERR,'>','/dev/null' or die $!;
    $SIG{TERM} = 'IGNORE';
    if ($mode eq 'closed') { close $inherited }
    open my $f,'>',"$dir/pid" or die $!;
    print $f $$;
    close $f;
    if ($mode eq 'late') {
        sleep .15;
        syswrite $inherited,"late\n";
        _exit(0);
    }
    if ($mode eq 'cancel') {
        sleep .2;
        open my $cancel,'>',"$dir/cancel.json" or die $!;
        close $cancel;
    }
    if ($mode eq 'busy') {
        for (1..200) {syswrite $inherited,"noise\n"; sleep .05}
    }
    sleep 7;
    _exit(0);
}
sleep .001 until -s "$dir/pid";
_exit($mode eq 'hold' ? 7 : 0);
CHILD

for my $mode (qw(hold late busy closed cancel)) {
    subtest $mode => sub {
        my $dir=tempdir(CLEANUP=>1);
        my $start=time;
        my $r=WorkflowJob::execute($dir,[$^X,'-e',$worker,$dir,$mode]);
        my $elapsed=time-$start;
        open my $fh,'<',"$dir/pid" or die $!;
        my $pid=<$fh>;
        die "Bad fixture pid" unless $pid =~ /^\d+$/ && $pid>1;
        kill 'KILL',$pid if $mode ne 'late';
        cmp_ok($elapsed,'<',4,'bounded after foreground exit');
        is($r->{state},$mode eq 'cancel' ? 'cancelled' : 'finished','foreground status');
        is($r->{exit_status},$mode eq 'hold' ? 7 : 0,'original exit code');
        my $complete=$mode eq 'late'||$mode eq 'closed';
        is(!!$r->{output_complete},!!$complete,'EOF recorded separately');
        if ($mode eq 'hold'||$mode eq 'closed') {
            ok(grep($_==$pid,@{$r->{lingering_pids}//[]}), 'reports worker still in command group');
        }
        if ($mode ne 'busy') {
            my $expected="foreground\n".($mode eq 'late'?"late\n":'');
            is($r->{output_sha256},sha256_hex($expected),'hash covers captured bytes');
            is($r->{output_bytes},length $expected,'byte count');
        }
    };
}
my $dir=tempdir(CLEANUP=>1);
my $r=WorkflowJob::execute($dir,[$^X,'-e','close STDOUT; close STDERR; select undef,undef,undef,.2; exit 23']);
is($r->{exit_status},23,'EOF before exit still waits for foreground status');
ok($r->{output_complete},'empty output complete');
$r=WorkflowJob::execute($dir,[$^X,'-e','kill 9,$$']);
is($r->{state},'interrupted','preserve signal exit');
is($r->{signal},9,'preserve signal number');
done_testing;
