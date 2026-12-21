package Runs;
use strict;
use warnings;
use JSON::PP;
use Fcntl qw(:flock);
use Cwd qw(abs_path);
use File::Path qw(make_path);
our $dir = ($ENV{XDG_STATE_HOME} || "$ENV{HOME}/.local/state") . '/servitor';
our $db = "$dir/runs.sqlite3";
sub uuid {
    open my $fh, '<', '/proc/sys/kernel/random/uuid' or die "uuid: $!";
    chomp(my $id = <$fh> // die "Cannot read UUID\n");
    return $id;
}
sub quote_sql {
    my ($s) = @_;
    return 'NULL' unless defined $s;
    $s =~ s/'/''/g;
    return "'$s'";
}
sub query {
    my ($read, $sql) = @_;
    open my $pipe, '-|', 'sqlite3', ($read ? '-readonly' : ()), '-batch', '-bail',
        '-cmd', '.timeout 10000', '-json', $db, $sql or die "sqlite3: $!";
    local $/;
    my $out = <$pipe>;
    close $pipe or die "sqlite3 failed\n";
    return length($out // '') ? decode_json($out) : [];
}
sub has_launches_table {
    return -f $db && @{query(1,"SELECT 1 FROM sqlite_master WHERE type='table' AND name='runs'")};
}
sub at_queue {
    open my $queue, '-|', 'timeout', '-k', '1', '3', 'atq' or return;
    my %ids;
    my $valid = 1;
    while (<$queue>) {
        next unless /\S/;
        if (/^\s*(\d+)\s/) { $ids{$1}=1 }
        else { $valid=0 }
    }
    return \%ids if close($queue) && $valid;
    return;
}

# A missing queue entry can be a launch crossing into the runner. Change
# state only if the keyed runner has yet to claim entry in the same DB.
sub reopen_queue {
    my ($run) = @_;
    return 1 if $run->{state} eq 'resubmit';
    my ($lock,$condition,$reason);
    my ($id,$at) = map { quote_sql($_) } @$run{qw(run_id at_id)};
    if ($run->{state} eq 'submitting') {
        # Drain can encounter a scheduler that died on either side of at
        # acceptance. Serialize parking with all submissions of this key.
        return unless ($run->{run_id}//'') =~ /\A[0-9a-f-]{36}\z/;
        open $lock,'>>',"$dir/launch-locks/$run->{run_id}" or return;
        flock($lock,LOCK_EX|LOCK_NB) or return;
        return unless @{query(1,"SELECT 1 FROM sqlite_master WHERE type='table' AND name='run_resources'")};
        my ($owner) = @{query(1,"SELECT submitter,identity FROM run_resources WHERE run=$id")};
        return if $owner && $owner->{identity} && identity($owner->{submitter}) eq $owner->{identity};
        $condition = "state='submitting'";
        $reason = 'Scheduler interrupted before submission receipt';
    } else {
        return unless $run->{state} eq 'queued' && ($run->{at_id}//'') =~ /\A\d+\z/;
        my $queue = at_queue();
        return unless $queue && !$queue->{$run->{at_id}};
        $condition = "state='queued' AND at_id=$at";
        $reason = 'Scheduler queue entry missing before runner entry';
    }
    # Older schedulers may have queued launches without an entry fence.
    return unless query(1,"SELECT count(*) AS tables FROM sqlite_master
        WHERE name IN ('launch_keys','launch_entries','stopped')")->[0]{tables} == 3;
    my ($receipt) = @{query(0,"BEGIN IMMEDIATE;
        UPDATE runs SET state='resubmit',detail='$reason',
            at_id=NULL,updated=unixepoch()
        WHERE id=$id AND $condition
            AND EXISTS (SELECT 1 FROM launch_keys WHERE run_id=$id)
            AND NOT EXISTS (SELECT 1 FROM launch_entries WHERE run_id=$id)
            AND NOT EXISTS (SELECT 1 FROM stopped WHERE run=$id);
        INSERT INTO events SELECT id,updated,state,detail FROM runs WHERE id=$id AND changes()>0;
        SELECT changes() AS reopened;
        COMMIT;")};
    return $receipt->{reopened};
}

# Inherited Git paths (for example from a parent hook) describe the
# caller, not the checkout currently being inspected.
our @git_location = qw(GIT_DIR GIT_COMMON_DIR GIT_WORK_TREE GIT_OBJECT_DIRECTORY
    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_INDEX_FILE GIT_PREFIX);

# Probe the marker itself. A normal discovery command at a placeholder
# can walk past it to an enclosing checkout and report a false match.
sub git_marker {
    my ($marker) = @_;
    return 0 unless -f $marker || -f "$marker/HEAD";
    my $pid = fork() // die "Cannot check Git root: $!\n";
    if (!$pid) {
        require POSIX;
        delete @ENV{@git_location};
        open STDOUT,'>','/dev/null' or POSIX::_exit(126);
        open STDERR,'>&',\*STDOUT or POSIX::_exit(126);
        exec 'git','rev-parse','--resolve-git-dir',$marker or POSIX::_exit(127);
    }
    waitpid($pid,0) == $pid or die "Cannot wait for Git root check: $!\n";
    return 1 if $? == 0;
    return 0 if $? == (128 << 8);
    die "Cannot validate Git marker $marker\n";
}

sub project {
    my $path = abs_path('.');
    my $p = $path;
    while (1) {
        # Leave a damaged local checkout for explicit validation. A broken
        # ancestor marker must neither capture this directory nor hide Git above it.
        return $p if ($p eq $path && -e "$p/.git") || git_marker("$p/.git");
        last if $p eq '/';
        $p =~ s{/[^/]+$}{};
        $p ||= '/';
    }
    return $path;
}
sub identity {
    my ($pid) = @_;
    return '' unless defined $pid && $pid =~ /^\d+$/;
    open my $boot, '<', '/proc/sys/kernel/random/boot_id' or return '';
    chomp(my $id = <$boot>);
    open my $stat, '<', "/proc/$pid/stat" or return '';
    local $/;
    my $line = <$stat> // '';
    $line =~ s/^.*\) //s or return '';
    my @fields = split ' ', $line;
    return '' if !$fields[19] || $fields[0] eq 'Z';
    return "$id/$fields[19]";
}
1;
