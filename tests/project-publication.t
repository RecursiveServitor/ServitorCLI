#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use Time::HiRes qw(time sleep);

my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME} = "$tmp/state";
sub put {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub out {
    open my $fh,'-|',@_ or die $!;
    my $value = do { local $/; <$fh> // '' };
    close $fh or die "@_ failed";
    chomp $value;
    return $value;
}
sub call { decode_json(out($cli,@_)) }
sub head { out(qw(git rev-parse preview)) }
# Fail locally if a fixture error would otherwise start a recovery provider.
put('at',"#!/bin/sh\nexit 1\n");
chmod 0700,'at' or die $!;
local $ENV{PATH} = "$tmp:$ENV{PATH}";
out(qw(git init -q));
out(qw(git config user.name test));
out(qw(git config user.email test@example.org));
out(qw(git commit -qm base --allow-empty));
out(qw(git branch preview));
my $base = head();
put('output','hello');
out(qw(git add output));
out(qw(git commit -qm candidate));
my $candidate = out(qw(git rev-parse HEAD));

# The project decides how to settle a disputed summary. The controller
# knows neither the expected output nor the format of the observation.
put('inspect',<<'EXEC');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $r = decode_json(<STDIN>);
my $id = $r->{refs}{candidate};
open my $f,'-|','git','show',"$id:output" or die $!;
my $seen = <$f>;
close $f or die $!;
my $ok = $seen eq ($r->{visit} eq 'compare' ? $r->{refs}{summary} : 'hello');
print encode_json({outcome=>$ok ? 'accept' : 'dispute',refs=>{candidate=>$id,observation=>"observed $seen"}});
EXEC
chmod 0700,'inspect' or die $!;
put('definition',encode_json({initial=>'compare',states=>[qw(compare reproduce ship done)],terminal=>['done'],transitions=>[
    {from=>'compare',name=>'question',to=>'reproduce',requires=>['candidate']},
    {from=>'compare',name=>'accept',to=>'ship',requires=>[qw(candidate observation)]},
    {from=>'reproduce',name=>'authorize',to=>'ship',requires=>[qw(candidate observation)]},
    {from=>'ship',name=>'finish',to=>'done',requires=>[qw(candidate verification)]}]}));
put('policy',encode_json({definition=>'preview',states=>{
    compare=>{executor=>'./inspect',outcomes=>{accept=>'accept',dispute=>'question'}},
    reproduce=>{executor=>'./inspect',outcomes=>{accept=>'authorize',dispute=>undef}},
    ship=>{publish_ref=>'refs/heads/preview',verification_ref=>'observation',outcomes=>{integrated=>'finish'}}}}));
call(qw(workflow definition publish --id preview --expected 0 --file definition));
sub start {
    call(qw(workflow instance start --definition preview --revision 1 --id),$_[0],
        '--ref',"candidate=$candidate",qw(--ref summary=wrong));
}
start('copied');
call(qw(workflow transition apply --id copied --expected 0 --name accept --operation-id external),
    '--ref',"candidate=$candidate",'--ref','observation=observed hello');
like(call(qw(step --policy policy))->{detail},qr/recorded result/,'copied refs do not identify a producer');
is(head(),$base,'unrecorded approval leaves Git unchanged');

start('checked');
my $deadline = time+45;
my $trace;
while (time < $deadline) {
    my $step = call(qw(step --policy policy));
    die $step->{detail} if ($step->{event}//'') eq 'blocked';
    if (($step->{event}//'') eq 'transition_receipt') {
        $trace = call(qw(executor trace checked));
        last if $trace->{instance}{terminal};
        is(head(),$base,'no write before publication');
    }
    sleep 0.04 if $step->{status};
}
is(head(),$candidate,'authorized observation advances the branch');
my @history = @{$trace->{history}};
is_deeply([map { $_->{name} } @history],[qw(question authorize finish)],'project routes dispute to its own remedy');
is($history[-1]{refs}{verification},'observed hello','receipt carries the selected observation');
my $publication = call(qw(action show),$history[-1]{operation_id});
is_deeply($publication->{data}{decision}{basis},[$history[1]{operation_id}],'receipt binds the authorizing result');
done_testing;
