#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use IPC::Open2;
use JSON::PP;
use Test::More;

my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME} = "$tmp/state";
delete @ENV{qw(SERVITOR_CONTROL_PROJECT SERVITOR_EXECUTOR_SCOPE SERVITOR_EXECUTOR_REQUEST)};

sub run {
    open my $fh,'-|',$cli,@_ or die $!;
    local $/;
    my $out = <$fh> // '';
    return close($fh) ? $out : undef;
}
sub one { decode_json(run(@_) // die "failed @_") }
sub save {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub put {
    my $pid = open2(my $out,my $in,$cli,qw(executor put));
    print {$in} $_[0];
    close $in or die $!;
    my $row = <$out>;
    waitpid($pid,0);
    die "put failed" if $?;
    return decode_json($row);
}

ok(!defined run(qw(executor context)), 'no invented visit outside dispatch');
ok(!defined run(qw(executor get ../other)), 'refs cannot be paths');
for my $bytes ('', "a\0b\xff" x 20000) {
    my $receipt = put($bytes);
    is_deeply($receipt,{ref=>'sha256:'.sha256_hex($bytes),bytes=>length($bytes)},'byte identity');
    is_deeply(put($bytes),$receipt,'same bytes replay');
    is(run(qw(executor get),$receipt->{ref}),$bytes,'raw round trip');
    mkdir 'other' unless -d 'other';
    chdir 'other' or die $!;
    ok(!defined run(qw(executor get),$receipt->{ref}),'another project cannot resolve this ref');
    chdir $tmp or die $!;
}

my $broken = put('original');
my ($path) = glob "$tmp/state/servitor/servitor/*/artifacts/" . sha256_hex('original');
save($path,'changed');
ok(!defined run(qw(executor get),$broken->{ref}), 'digest mismatch fails before returning content');

# Record a successful baseline. The project owns the units and observation names.
save('definition', encode_json({initial=>'measure',states=>[qw(measure done)],terminal=>['done'],
    transitions=>[{from=>'measure',to=>'done',name=>'finish',requires=>['sample']}]}));
one(qw(workflow definition publish --id baseline --expected 0 --file definition));
one(qw(workflow instance start --id source --definition baseline --revision 1));
my $sample = put(encode_json({probes=>[qw(render render)],seconds=>10}));
one(qw(workflow transition apply --id source --expected 0 --operation-id observed --name finish --ref),"sample=$sample->{ref}");
one(qw(workflow definition publish --id baseline --expected 1 --file definition));
my $before = one(qw(executor trace source));
is($before->{definition}{revision},1,'trace uses pinned revision');
is($before->{history}[0]{refs}{sample},$sample->{ref},'trace preserves arbitrary refs');

# This whole decision procedure belongs to the disposable project.
save('analyze', <<'EXEC');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use IPC::Open2;
my $cli = $ENV{SERVITOR_CLI};
sub api {
    open my $fh,'-|',$cli,'executor',@_ or die $!;
    my $row = decode_json(<$fh>);
    close $fh or die "api @_";
    return $row;
}
my $request = api('context');
die "different dispatch" unless $request->{launch_id} eq decode_json(<STDIN>)->{launch_id};
my $trace = api('trace',$request->{refs}{source});
my $sample = api('get',$trace->{history}[0]{refs}{sample});
my @probes = @{$sample->{probes}};
my $reason = 'retain repeated observations to measure variation';
if ($request->{refs}{method} eq 'fast' && $probes[0] eq $probes[1]) {
    pop @probes;
    $reason = 'remove duplicate render';
}
my $pid = open2(my $out,my $in,$cli,qw(executor put));
print {$in} encode_json({probes=>\@probes,reason=>$reason,source=>$request->{refs}{source}});
close $in or die $!;
my $ref = decode_json(<$out>)->{ref};
waitpid($pid,0);
die if $?;
print encode_json({outcome=>'ready',refs=>{plan=>$ref}});
EXEC
chmod 0700,'analyze' or die $!;
save('analysis',encode_json({initial=>'choose',states=>[qw(choose recorded)],terminal=>['recorded'],
    transitions=>[{from=>'choose',to=>'recorded',name=>'record',requires=>['plan']}]}));
save('policy',encode_json({definition=>'analysis',states=>{choose=>{executor=>"$tmp/analyze",outcomes=>{ready=>'record'}}}}));
one(qw(workflow definition publish --id analysis --expected 0 --file analysis));
for my $method (qw(fast repeat)) {
    one(qw(workflow instance start --id),$method,qw(--definition analysis --revision 1 --ref source=source --ref),"method=$method");
    for (1..18) {
        one(qw(step --policy policy));
        last if one(qw(workflow instance show --id),$method)->{terminal};
    }
    my $trace = one(qw(executor trace),$method);
    my $plan = one(qw(executor get),$trace->{history}[0]{refs}{plan});
    is_deeply($plan->{probes},$method eq 'fast' ? ['render'] : [qw(render render)],"$method executor chooses method");
    like($plan->{reason},qr/./,'reason survives dispatch');
}
is_deeply(one(qw(executor trace source)),$before,'both methods preserve original evidence');

# A separate project tool owns the interpretation and the simulated release.
# Its inputs and outputs are opaque to Servitor.
save('publish', <<'PROJECT');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my ($cli,$ref,$minimum) = @ARGV;
open my $fh,'-|',$cli,qw(executor get),$ref or die $!;
my $plan = decode_json(<$fh>);
close $fh or die "missing plan";
exit 3 if grep { $_ ne 'render' } @{$plan->{probes}};
my @observations;
for (@{$plan->{probes}}) {
    push @observations, uc('hello');
}
exit 3 if @observations < $minimum || grep { $_ ne 'HELLO' } @observations;
open my $out,'>','release' or die $!;
print {$out} $observations[0];
close $out or die $!;
PROJECT
my $fast = one(qw(executor trace fast))->{history}[0]{refs}{plan};
is(system($^X,'publish',$cli,$fast,2),3<<8,'project requiring a repeat declines the shortcut');
ok(!-e 'release','declined method left the target alone');
is(system($^X,'publish',$cli,$fast,1),0,'same shortcut meets a different project requirement');
ok(-s 'release','project tool publishes the result');
done_testing;
