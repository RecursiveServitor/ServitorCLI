#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use POSIX qw(_exit);
use Test::More;

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = "$dir/state";
my $db = "$ENV{XDG_STATE_HOME}/servitor/queue.sqlite3";
END { chdir '/' }

sub invoke {
    my $pid = open my $fh,'-|';
    die $! unless defined $pid;
    unless ($pid) {
        open STDERR,'>',"$dir/error" or _exit(1);
        exec $cli,'queue',@_ or _exit(1);
    }
    local $/;
    my $out = <$fh> // '';
    close $fh;
    die "queue interrupted" if $? & 127;
    return ($? >> 8,$out);
}
sub line {
    my ($code,$out) = invoke(@_);
    die "queue @_ exited $code" if $code || !length $out;
    return $out;
}
sub item { decode_json(line(@_)) }
sub rejected {
    my ($status,$label,@args) = @_;
    my ($code,$out) = invoke(@args);
    is_deeply([$code,$out],[$status,''],$label);
}
sub sql {
    open my $fh,'-|','sqlite3','-batch','-bail',$db,$_[0] or die $!;
    my $out = do { local $/; <$fh> // '' };
    close $fh or die "fixture database error";
    chomp $out;
    return $out;
}
sub git { system('git',@_) == 0 or die "git @_" }
sub claimed {
    my ($ref,@more) = @_;
    my $id = item('submit','--ref',$ref,'--provider','test',@more)->{id};
    return item('claim','--id',$id);
}
sub lose_reply {
    my $pid = fork // die $!;
    unless ($pid) {
        open STDOUT,'>','/dev/null' or _exit(1);
        exec $cli,'queue',@_ or _exit(1);
    }
    waitpid($pid,0);
    is($?,0,"$_[0] committed with its reply discarded");
}

git('init','-q',"$dir/main");
chdir "$dir/main" or die $!;
git(qw(-c user.name=trial -c user.email=trial@example.org commit -qm base --allow-empty));
git('worktree','add','-q','--detach',"$dir/tree");
git('clone','-q','.',"$dir/clone");

my $first = claimed('before upgrade');
sql('DROP TABLE queue_settlements');
my @complete = ('complete','--id',$first->{id},'--token',$first->{token},
    '--operation-id','finish-1','--result',"exact 'result'\nsecond line");
lose_reply(@complete);
my $raw = line(@complete);
is($raw,sql("SELECT receipt FROM queue_settlements")."\n",'returns the stored wire receipt');
my $receipt = decode_json($raw);
is($receipt->{operation_id},'finish-1','operation identity');
is($receipt->{action},'complete','settlement verb');
is($receipt->{state},'completed','live claim survived upgrade');
is($receipt->{result},$complete[-1],'opaque result preserved');
ok(JSON::PP::is_bool($receipt->{ready}) && !$receipt->{ready},'readiness remains a JSON boolean');
ok(!exists $receipt->{submission_key},'absent key stays absent');
unlike($raw,qr/\Q$first->{token}\E/,'claim token omitted from output');
unlike(sql("SELECT request_digest,receipt FROM queue_settlements"),qr/\Q$first->{token}\E/,'no plaintext token retained');
chdir "$dir/tree" or die $!;
is(line(@complete),$raw,'linked worktree recovers byte-identical receipt');
my @changed = @complete;
$changed[-1] .= ' ';
rejected(73,'changed result conflicts',@changed);
$changed[-1]=$complete[-1];
$changed[4]='different-token';
rejected(73,'changed token conflicts',@changed);
rejected(73,'override cannot replay token request','complete','--id',$first->{id},'--override',
    '--operation-id','finish-1','--result',$complete[-1]);
rejected(73,'changed action conflicts','release','--id',$first->{id},'--token',$first->{token},
    '--operation-id','finish-1');
rejected(49,'new operation against retired token is stale','release','--id',$first->{id},
    '--token',$first->{token},'--operation-id','unused');
is(sql("SELECT count(*) FROM queue_settlements"),1,'rejections record no operations');
chdir "$dir/clone" or die $!;
rejected(49,'another clone cannot retrieve the receipt',@complete);
my $other = claimed('foreign');
is(item('release','--id',$other->{id},'--override','--operation-id','finish-1')->{state},
    'pending','a separate project can reuse the same operation ID');
chdir "$dir/main" or die $!;

my $fail = claimed("special\nref",'--tag','z','--tag','a','--after',$first->{id},'--key','key');
my $reason = "f\xC3\xA6ilure\n'quoted'";
my @fail = ('fail','--id',$fail->{id},'--token',$fail->{token},'--reason',$reason,'--operation-id','unused');
lose_reply(@fail);
my $failed = item(@fail);
is($failed->{reason},"f\x{e6}ilure\n'quoted'",'failure reason retains Unicode and newlines');
is($failed->{submission_key},'key','submission key preserved');
is_deeply($failed->{tags},[qw(a z)],'tag set preserved');
is_deeply($failed->{prerequisites},[$first->{id}],'prerequisite list preserved');
ok(!$failed->{ready} && $failed->{state} eq 'failed','terminal failure is not ready');
my @changed_reason=@fail;
$changed_reason[6]='another';
rejected(73,'changed failure reason conflicts',@changed_reason);

for my $override (0,1) {
    my $claim = claimed("release $override");
    my $id = $claim->{id};
    my @authority = $override ? ('--override') : ('--token',$claim->{token});
    my @release = ('release','--id',$id,@authority,'--operation-id',"release-$override");
    lose_reply(@release);
    my $later = item('claim','--id',$id);
    my $wire = line(@release);
    my $old = decode_json($wire);
    ok($old->{ready} && $old->{state} eq 'pending','replay returns original ready snapshot');
    is(item('first','--id',$id,'--claim-token',$later->{token})->{state},'claimed','new claim survives replay');
    rejected(49,'retired token cannot settle a new claim','fail','--id',$id,'--token',$claim->{token},
        '--reason','late','--operation-id',"stale-$override");
    rejected(73,'different item conflicts even when it is currently claimed','complete','--id',$id,
        '--token',$first->{token},'--operation-id','finish-1','--result',$complete[-1]);
    my $legacy = item('complete','--id',$id,'--token',$later->{token},'--result','new');
    ok(!exists $legacy->{operation_id} && !exists $legacy->{action},'legacy output shape preserved');
    is(line(@release),$wire,'older release is byte-identical even after completion');
    is(item('first','--id',$id)->{result},'new','replay cannot undo completion');
}

my $atomic = claimed('rollback');
my @atomic = ('complete','--id',$atomic->{id},'--token',$atomic->{token},'--result','ok','--operation-id','rollback');
sql("CREATE TRIGGER fault BEFORE INSERT ON queue_settlements BEGIN SELECT RAISE(ABORT,'cut receipt'); END;");
my ($status,$out) = invoke(@atomic);
ok($status && !$out,'receipt write failure returns no success');
is(item('first','--id',$atomic->{id},'--claim-token',$atomic->{token})->{state},'claimed','update rolled back');
is(sql("SELECT count(*) FROM queue_settlements WHERE operation_id='rollback'"),0,'no partial receipt');
sql('DROP TRIGGER fault');
is(item(@atomic)->{state},'completed','original request can still commit');

# Start all clients before opening the gate. Every successful client must
# observe the exact same bytes, independently of who acquired the lock first.
sub race {
    my (@requests) = @_;
    pipe(my $start,my $gate) or die $!;
    my @pids;
    for my $i (0..$#requests) {
        my $pid = fork // die $!;
        unless ($pid) {
            close $gate;
            sysread($start,my $signal,1);
            open STDOUT,'>',"$dir/$i.out" or _exit(1);
            open STDERR,'>',"$dir/$i.err" or _exit(1);
            exec $cli,'queue',@{$requests[$i]} or _exit(1);
        }
        push @pids,$pid;
    }
    close $start;
    close $gate;
    my @responses;
    for my $i (0..$#pids) {
        waitpid($pids[$i],0);
        my $status = $?;
        open my $f,'<',"$dir/$i.out" or die $!;
        local $/;
        push @responses,[$status,scalar(<$f>) // ''];
    }
    return @responses;
}
my $r = claimed('race');
my @request = ('release','--id',$r->{id},'--token',$r->{token},'--operation-id','race');
my @responses = race((\@request) x 6);
my $winner = line(@request);
is_deeply(\@responses,[( [0,$winner] ) x 6],'concurrent identical operations share one receipt');
is(sql("SELECT count(*) FROM queue_settlements WHERE operation_id='race'"),1,'single commit');
my @claims = (claimed('a'),claimed('b'));
my @rivals = map { ['release','--id',$_->{id},'--override','--operation-id','rivals'] } @claims;
my @raced = race(@rivals);
is_deeply([sort {$a <=> $b} map {$_->[0]} @raced],[0,73<<8],'conflicting writers get one winner and one conflict');
for my $i (0,1) {
    is(item('first','--id',$claims[$i]{id})->{state},$raced[$i][0]?'claimed':'pending','only winning item changed');
}
done_testing;
