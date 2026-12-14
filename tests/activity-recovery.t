#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use Cwd qw(abs_path);
use Test::More;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;

my $root = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{TMPDIR} = $root;
local $ENV{PATH} = "$root:/usr/bin:/bin";
my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $examples = "$FindBin::Bin/../docs/workflow-examples";
my $fixture = "$root/docs/workflow-examples/activity";
make_path("$root/bin",$fixture,"$fixture/../improvement");
symlink $cli,"$root/bin/servitor" or die $!;
copy("$examples/improvement/Project.pm","$fixture/../improvement/Project.pm") or die $!;
for (qw(live prompt activity recover)) {
    copy("$examples/activity/$_","$fixture/$_") or die $!;
}
# Historical evidence only. Never apply the trailing JSON to a workflow.
my $old = decode_json(read_bytes("$examples/activity/first-attempt.json"));
my $stdout = encode_utf8($old->{stdout});
is(sha256_hex($stdout),$old->{stdout_sha256},'saved stdout matches first live attempt');
ok(!eval { decode_json($stdout) },'original reply was not a workflow result');
my ($answer,$line) = $stdout =~ /\A(.*)\n([^\n]+)\n\z/s;
my $refs = decode_json($line)->{refs};
is($refs->{before},'sha256:'.sha256_hex(read_bytes("$examples/activity/activity")),'original input found');
is($refs->{program},'sha256:'.sha256_hex(encode_utf8($old->{program})),'original candidate found');
is($refs->{explanation},'sha256:'.sha256_hex($answer),'original explanation found');

# Synchronous scheduler, as in workflow-recovery.t. No network or model.
save_bytes("$root/at",<<'AT');
#!/bin/sh
set -eu
file=$(mktemp)
cat > "$file"
sh "$file" >&2 || :
rm -f -- "$file"
echo 'job 1 at now' >&2
AT
save_bytes("$root/codex",<<'CODEX');
#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
my $prompt = do { local $/; <STDIN> };
open my $calls,'>>','../calls' or die $!;
print {$calls} "invoked\n";
close $calls or die $!;
open my $mode,'<',"$FindBin::Bin/mode" or die $!;
my $case = <$mode>;
open my $program,'>','activity' or die $!;
print {$program} $case eq 'partial' ? 'unfinished' : 'candidate';
close $program or die $!;
exit 2 if $case eq 'partial';
exit 0 if $case eq 'missing';
my ($output) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '-o' } 0..$#ARGV;
open my $f,'>',$output or die $!;
print {$f} "Proposed a change\n";
CODEX
chmod 0700,"$root/at","$root/codex" or die $!;

# Faults happen after completion publication and before the workflow
# receives a valid result. No test hooks in the example adapter.
my $adapter = read_bytes("$examples/activity/propose");
my $fault = <<'FAULT';
my $case = $ENV{ACTIVITY_FAULT};
if ($case eq 'changed' || $case eq 'unavailable') {
    my $path = "$dir/completed.json";
    my $r = decode_json(read_bytes($path));
    $r->{inputs}{brief} .= 'changed' if $case eq 'changed';
    $r->{result}{refs}{explanation} = 'sha256:'.('0' x 64) if $case eq 'unavailable';
    save_bytes($path,encode_json($r));
}
if ($case eq 'lost') {
    save_bytes('work/activity','later workspace edit');
    unlink "$dir/answer" or die $!;
}
if ($case eq 'pending') {
    rename "$dir/completed.json","$dir/pending" or die $!;
}
exit 0 if $case eq 'lost';
print "Provider output before the result.\n";
FAULT
$adapter =~ s/^emit\(/$fault\nemit(/m or die 'missing response boundary';
save_bytes("$fixture/propose",$adapter);

for my $case (qw(noisy lost missing partial pending changed unavailable)) {
    subtest $case => sub {
        local $ENV{ACTIVITY_FAULT} = $case;
        save_bytes("$root/mode",$case);
        my $pid = open my $pipe,'-|';
        die $! unless defined $pid;
        if (!$pid) {
            open STDERR,'>',"$root/err" or die $!;
            exec 'timeout','40',$^X,"$fixture/live",'--live' or die $!;
        }
        my @lines = <$pipe>;
        my $ok = close $pipe;
        my ($dir) = $lines[0] =~ /^Trial directory (.+)$/;
        chdir $dir or die $!;
        local $ENV{SERVITOR_CLI} = $cli;
        local $ENV{XDG_STATE_HOME} = "$dir/state";
        is(read_bytes('calls'),"invoked\n",'one provider request');
        my $trace = api(qw(executor trace experiment));
        my $action = api(qw(action list --instance experiment));
        my $id = $action->{data}{launch_id};
        my $file = ".servitor/attempts/$id/completed.json";
        if ($case eq 'noisy' || $case eq 'lost') {
            ok($ok,'controller recovered') or diag read_bytes("$root/err");
            is(scalar @{$trace->{history}},1,'one transition');
            is($action->{data}{recovered_by}{provider},'activity-recovery','local recovery adapter');
            my $refs = decode_json(read_bytes($file))->{result}{refs};
            is_deeply($trace->{history}[0]{refs},$refs,'original result committed');
            open my $out,'-|',$cli,qw(executor get),$refs->{program} or die $!;
            is(scalar <$out>,'candidate','immutable candidate survives workspace changes');
            close $out or die $!;
        } else {
            ok(!$ok,'driver stops');
            is($action->{state},'recovery_blocked','ambiguous visit preserved') or diag read_bytes("$root/err");
            is(scalar @{$trace->{history}},0,'no completion inferred');
            ok(!-e $file,'no receipt after incomplete invocation') if $case =~ /^(partial|missing|pending)$/;
            is(read_bytes('work/activity'),$case eq 'partial' ? 'unfinished' : 'candidate','workspace preserved');
        }
        api('step');
        is(read_bytes('calls'),"invoked\n",'restart does not relaunch');
    };
}
done_testing;
