#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use IPC::Open2;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep time);

my $cli = "$FindBin::Bin/../bin/servitor";
my $root = tempdir(CLEANUP=>1);
END { chdir "/" }
local $ENV{XDG_STATE_HOME} = "$root/state";
delete @ENV{qw(SERVITOR_CONTROL_PROJECT SERVITOR_EXECUTOR_SCOPE)};
my $registry = '.servitor/workflows.json';
sub save {
    open my $f,'>',$_[0] or die $!;
    print {$f} $_[1] or die $!;
    close $f or die $!;
}
sub read_file { open my $f,'<',$_[0] or die $!; local $/; return scalar <$f> }
sub output {
    open my $f,'-|',@_ or die $!;
    local $/;
    my $out = <$f>;
    close $f or die "@_ failed";
    return $out;
}
sub one { decode_json(output($cli,@_)) }
sub trace { one(qw(executor trace),$_[0]) }
sub start {
    save('brief',encode_json({id=>$_[0],title=>'Render',brief=>$_[0]}));
    return one(qw(project brief --file brief));
}
sub advance_to {
    my ($condition) = @_;
    my $deadline = time + 45;
    while (time < $deadline) {
        my $event = one('step');
        return $event if $condition->($event);
        sleep 0.1 if ($event->{status}//'') eq 'idle';
    }
    die "Controller did not reach expected state";
}
sub proposal {
    my $pid = open2(my $out,my $in,$cli,qw(executor put));
    print {$in} encode_json($_[0]);
    close $in or die $!;
    my $ref = decode_json(<$out>)->{ref};
    waitpid($pid,0);
    die if $?;
    return $ref;
}

system('git','init','-q',"$root/project")==0 or die;
chdir "$root/project" or die $!;
mkdir '.servitor' or die $!;
save('render',<<'EXEC');
#!/usr/bin/env perl
use strict; use warnings; use JSON::PP;
my $r = decode_json(<STDIN>);
print encode_json({outcome=>'ok',refs=>{candidate=>uc($r->{refs}{brief})}});
EXEC

# A project-owned destination with separate write permission and receipt reads.
save('publish',<<'ADAPTER');
#!/usr/bin/env perl
use strict; use warnings; use JSON::PP;
my $q = decode_json(do { local $/; <STDIN> });
my $key = $q->{operation_id};
my $state = -e $key ? 'present' : 'absent';
if ($ARGV[0] eq 'apply') {
    open my $calls,'>>','attempts' or die $!;
    print {$calls} "$key\n";
    close $calls or die $!;
    exit 1 unless -e 'publish-grant';
    open my $f,'>',$key or die $!;
    print {$f} $q->{candidate};
    close $f or die $!;
    exit 1 if -e 'lose-ack';
    $state = 'present';
}
print encode_json({state=>$state,target=>$q->{target},candidate=>$q->{candidate},release=>$key});
ADAPTER

# This helper belongs entirely to the fixture. The extra registry field is
# private to cooperating editors. One rename publishes choice and receipt.
save('select',<<'SELECT');
#!/usr/bin/env perl
use strict; use warnings; use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Fcntl qw(:flock);
use File::Temp qw(tempfile);
my ($cli,$base,$ref,$cut) = @ARGV;
open my $pipe,'-|',$cli,qw(executor get),$ref or die $!;
my $proposal = decode_json(<$pipe>);
close $pipe or die $!;
my $choice = {render=>'single','render render'=>'repeat'}->{join ' ',@{$proposal->{probes}}} // die;
my $file = '.servitor/workflows.json';
open my $lock,'>>','registry.lock' or die $!;
flock($lock,LOCK_EX) or die $!;
open my $in,'<',$file or die $!;
my $raw = do { local $/; <$in> };
my $registry = decode_json($raw);
my $id = sha256_hex("$base/$ref");
exit 0 if ($registry->{edit}//'') eq $id;
exit 2 unless sha256_hex($raw) eq $base;
exit 3 unless -e 'selection-grant';
$registry->{edit} = $id;
$registry->{entry_points}{brief} = $choice;
my ($out,$path) = tempfile(DIR=>'.servitor');
print {$out} encode_json($registry);
close $out or die $!;
kill 9,$$ if $cut eq 'before';
rename $path,$file or die $!;
kill 9,$$ if $cut eq 'after';
SELECT
chmod 0700,qw(render publish select) or die $!;
for my $name (qw(single repeat)) {
    my @steps = $name eq 'single' ? ('render') : qw(render again);
    my (@edges,%policy);
    for my $i (0..$#steps) {
        push @edges,{from=>$steps[$i],to=>$steps[$i+1]//'publish',name=>'rendered',requires=>['candidate']};
        $policy{$steps[$i]} = {executor=>'render',outcomes=>{ok=>'rendered'}};
    }
    push @edges,{from=>'publish',to=>'done',name=>'released',requires=>[qw(candidate release)]};
    $policy{publish} = {effect=>{adapter=>'publish',target=>'preview'},outcomes=>{published=>'released'}};
    save(".servitor/$name.json",encode_json({version=>1,id=>$name,policy=>{states=>\%policy},
        definition=>{initial=>'render',states=>[@steps,qw(publish done)],terminal=>['done'],transitions=>\@edges}}));
}
save($registry,encode_json({version=>1,entry_points=>{brief=>'repeat'},
    workflows=>{single=>'.servitor/single.json',repeat=>'.servitor/repeat.json'}}));
system(qw(git add .servitor render publish select))==0 or die;
system(qw(git -c user.name=test -c user.email=test@example.org commit -qm baseline))==0 or die;
system(qw(git clone -q --no-local .),"$root/other")==0 or die;
my $original = output('git','show',"HEAD:$registry");
my $base = sha256_hex($original);
my $fast = proposal({probes=>['render'],reason=>'remove duplicate render'});
my $restore = proposal({probes=>[qw(render render)],reason=>'measure variation'});
sub change { system($^X,'select',$cli,$_[0],$_[1],$_[2]//'') }
my $old = start('original');
is(change($base,$fast),3<<8,'project requires authority to edit its registry');
save('selection-grant','');
is(change($base,$fast,'before'),9,'editor dies before rename');
is(read_file($registry),$original,'prior registry survives');
is(change($base,$fast,'after'),9,'editor dies after rename before reply');
my $adopted = read_file($registry);
is(change($base,$fast),0,'retry recognizes applied edit');
is(read_file($registry),$adopted,'no second edit');
is(change($base,$restore),2<<8,'competing editor with same predecessor loses');
my $new = start('optimized');
isnt($new->{definition},$old->{definition},'future visit uses the selected definition');
is_deeply(start('original'),$old,'replayed start still selects original');
chdir "$root/other" or die $!;
is(start('original')->{definition},$old->{definition},'another checkout with independent Git history retains its selection');
chdir "$root/project" or die $!;

save('publish-grant','');
save('lose-ack','');
my $lost = advance_to(sub { ($_[0]{event}//'') eq 'effect_observation_pending' });
my $action = one(qw(action show),$lost->{action});
my $key = $action->{data}{effect}{operation_id};
ok(-s $key,'write landed before acknowledgement loss');
my $pinned = trace($action->{instance});
unlink 'selection-grant','publish-grant','lose-ack';
my $current = sha256_hex($adopted);
is(change($current,$restore),3<<8,'withdrawn selection grant blocks restoration');
save('selection-grant','');
my @editors;
for (1..2) {
    my $pid = fork() // die $!;
    if (!$pid) {
        exec $^X,'select',$cli,$current,$restore,'' or die $!;
    }
    push @editors,$pid;
}
for my $pid (@editors) {
    waitpid($pid,0);
    is($?,0,'concurrent restore under fresh grant succeeds or replays');
}
is(decode_json(read_file($registry))->{edit},sha256_hex("$current/$restore"),'one restoration receipt');
is(change($base,$fast),2<<8,'old request stays stale after returning to the same choice');
is(start('restored')->{definition},$old->{definition},'future starts use the earlier definition');
is_deeply(trace($action->{instance}),$pinned,'restoration preserves outstanding visit and evidence');
ok(!-e 'publish-grant','selection did not restore external authority');

advance_to(sub {
    return 0 unless -f 'attempts' && read_file('attempts') =~ tr/\n// >= 3;
    return trace($action->{instance})->{instance}{terminal};
});
my @calls = split /\n/,read_file('attempts');
is(scalar @calls,3,'each adapter operation attempted once');
is(scalar(grep { $_ eq $key } @calls),1,'observation recovered the original write without replay');
is(trace($action->{instance})->{history}[-1]{refs}{release},$key,'receipt belongs to the original operation');
is(scalar(grep { -e $_ } @calls),1,'adapter denied every new write after revocation');
for my $id (qw(original optimized restored)) {
    my $history = trace($id)->{history};
    is(scalar(grep { $_->{name} eq 'rendered' } @$history),$id eq 'optimized' ? 1 : 2,
        "$id executed its pinned number of probes");
}
is(output('git','show',"HEAD:$registry"),$original,'baseline remains available in Git');
done_testing;
