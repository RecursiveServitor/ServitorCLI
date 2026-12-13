#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use POSIX qw(_exit);

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
END { chdir '/' }

sub invoke {
    my $pid = open my $fh,'-|';
    die $! unless defined $pid;
    unless ($pid) {
        open STDERR,'>',"$dir/error" or _exit(1);
        exec $cli,'queue',@_ or _exit(1);
    }
    my @out = <$fh>;
    my $ok = close $fh;
    die "queue process interrupted" if $? & 127;
    return undef unless $ok && @out;
    return decode_json($out[0]);
}

# Recreate the previous schema in this private fixture with one live token.
my $legacy = invoke(qw(submit --ref upgrade --provider fixture))->{id};
invoke('claim','--id',$legacy,qw(--token held)) or die "missing legacy claim";
system('sqlite3',"$dir/state/servitor/queue.sqlite3",
    'DROP TRIGGER forget_claims; DROP TRIGGER record_claim; DROP TABLE claim_history;') == 0 or die "fixture setup";
ok(invoke('claim','--id',$legacy,qw(--token held)),'existing claim survives upgrade');
ok(invoke('reassign','--id',$legacy,qw(--token before-upgrade --new-token held)),
    'pre-upgrade transfer can recover a lost receipt');
ok(invoke('release','--id',$legacy,qw(--override)),'operator can release an imported claim');
ok(!invoke('claim','--id',$legacy,qw(--token held)),'imported token stays retired after override');

# Two real processes contend to replace the same launch.
ok(invoke('claim','--id',$legacy,qw(--token outgoing)),'fresh claim after release');
pipe(my $start,my $gate) or die $!;
my %children;
for my $replacement (qw(red blue)) {
    my $pid = fork() // die $!;
    unless ($pid) {
        close $gate;
        sysread($start,my $signal,1);
        open STDOUT,'>',"$dir/$replacement" or _exit(1);
        open STDERR,'>',"$dir/$replacement.err" or _exit(1);
        exec $cli,'queue','reassign','--id',$legacy,qw(--token outgoing --new-token),$replacement or _exit(1);
    }
    $children{$pid} = $replacement;
}
close $start;
close $gate;
my @won;
for my $pid (keys %children) {
    waitpid($pid,0);
    push @won,$children{$pid} if $? == 0;
}
is(scalar @won,1,'exactly one reassignment commits');
my $winner = $won[0] // die "missing winner";
ok(!invoke('reassign','--id',$legacy,'--token',$winner,'--new-token','outgoing'),
    'the winning replacement cannot restore the retired token');
ok(!invoke('complete','--id',$legacy,qw(--token outgoing --result stale)),
    'late completion cannot settle the replacement');
ok(invoke('complete','--id',$legacy,'--token',$winner,qw(--result current)),
    'the new owner still holds the claim');

open my $db,'-|','sqlite3',"$dir/state/servitor/queue.sqlite3",
    'SELECT count(*) FROM claim_history;' or die $!;
is(scalar <$db>,"0\n",'terminal work retains no claim tokens');
close $db or die $!;

# Generate commands independently of the queue. A token identifies a single
# ownership interval. Only its exact incoming transfer is replayable.
sub trace {
    my ($seed) = @_;
    my $rng = $seed;
    my $pick = sub { $rng = ($rng * 48271) % 2147483647; return $_[$rng % @_] };
    my $item = invoke(qw(submit --ref task --provider fixture)) or die "submit failed";
    my $id = $item->{id};
    my ($current,$previous,%used,@trace);
    my @program = ('claim a','move a b','move a b','move z b','move b a','complete a',
        'release b','claim b','claim c','override','claim c','claim d');
    for (1..28) {
        my $token = $pick->('a'..'g');
        my $other = $pick->('a'..'g');
        push @program,$pick->("claim $token","move $token $other","release $token",
            "move current $other","complete stale","fail stale","claim current","release current");
    }
    push @program,'claim final','complete current';
    for my $instruction (@program) {
        my ($op,$token,$next) = split / /,$instruction;
        $token = $current // 'fresh' if ($token//'') eq 'current';
        $token = $pick->(sort grep { $_ ne ($current//'') } keys %used) if ($token//'') eq 'stale';
        push @trace, join(' ',grep { defined } $op,$token,$next);
        my @args = ($op eq 'move' ? 'reassign' : $op eq 'override' ? 'release' : $op,'--id',$id);
        push @args,defined($token) ? ('--token',"$seed-$token") : '--override';
        my $owns = defined $current && defined $token && $current eq $token;
        my $accept;
        if ($op eq 'claim') {
            $accept = $owns || (!defined($current) && !$used{$token});
            if ($accept && !$owns) {
                ($previous,$current) = (undef,$token);
                $used{$token} = 1;
            }
        } elsif ($op eq 'move') {
            push @args,'--new-token',"$seed-$next";
            $accept = defined($previous) && $previous eq $token && $current eq $next;
            if ($owns && !$used{$next}) {
                ($previous,$current) = ($token,$next);
                $used{$next} = $accept = 1;
            }
        } else {
            push @args,'--result','value' if $op eq 'complete';
            push @args,'--reason','failed' if $op eq 'fail';
            $accept = $owns || ($op eq 'override' && defined $current);
            ($previous,$current) = (undef,undef) if $accept;
        }
        my $result = invoke(@args);
        my $terminal = $accept && $op eq 'complete';
        my $view = invoke(qw(first --id),$id) or die 'lost queue item';
        my $state = $terminal ? 'completed' : defined($current) ? 'claimed' : 'pending';
        my $valid = !!$result == !!$accept && $view->{state} eq $state && !exists($view->{token});
        $valid &&= ($result->{token}//'') eq "$seed-$current" if $accept && defined $current;
        $valid &&= !!invoke(qw(first --id),$id,'--claim-token',"$seed-$current") if defined $current;
        $valid &&= ($view->{result}//'') eq 'value' if $terminal;
        die "expected $state and ".($accept ? 'receipt' : 'no receipt')." after ".join(' / ',@trace)."\n" unless $valid;
    }
}
my @seeds = defined $ENV{SERVITOR_TEST_SEED} ? ($ENV{SERVITOR_TEST_SEED}) : (7,29,101);
for my $seed (@seeds) {
    die "Invalid seed\n" unless $seed =~ /\A[1-9][0-9]{0,8}\z/;
    ok(eval { trace($seed); 1 },"claim history agrees after every command, seed $seed")
        or diag($@,"Replay with SERVITOR_TEST_SEED=$seed prove tests/claim-lifecycle.t");
}
done_testing();
