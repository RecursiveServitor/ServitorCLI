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

# A publication can require several independent follow-ups. A bad second
# target must leave neither a partial start nor an acknowledged source.
put('fanout',encode_json({initial=>'begin',states=>[qw(begin release done)],terminal=>['done'],transitions=>[
    {from=>'begin',to=>'release',name=>'choose',requires=>['published']},
    {from=>'release',to=>'done',name=>'send',requires=>['successors']}]}));
call(qw(workflow definition publish --id issue --expected 0 --file fanout));
call(qw(workflow instance start --id edition --definition issue --revision 1 --ref title=Bulletin));
call(qw(workflow transition apply --id edition --expected 0 --operation-id prepare --name choose),
    '--ref',"published=$candidate");
my $left = {selection=>'mirror',definition=>'preview',policy_digest=>'a' x 64};
my $right = {selection=>'verify',definition=>'preview',policy_digest=>'b' x 64};
my $batch = {transition=>'send',inputs=>{title=>'initial.title',commit=>'result.published'},
    targets=>[$left,$right]};
my @start = qw(workflow successor start-many --id edition --expected 1 --operation-id send --file batch);
for my $bad ([$left,{%$right,definition=>'absent'}],[$left,$left],[]) {
    put('batch',encode_json({%$batch,targets=>$bad}));
    ok(system($cli,@start)!=0,'invalid batch rejected');
    is(out($cli,qw(workflow instance list --id successor-send-0)),'','no orphan from first destination');
}
is(call(qw(workflow instance show --id edition))->{state},'release','source remains open');
put('batch',encode_json($batch));
my $sent = call(@start);
is_deeply(call(@start),$sent,'exact replay is stable');
my $members = decode_json($sent->{refs}{successors});
is_deeply([map { $_->{selection} } @$members],[qw(mirror verify)],'order preserved');
for my $member (@$members) {
    my $copy = call(qw(workflow instance show --id),$member->{instance});
    is_deeply($copy->{refs},{title=>'Bulletin',commit=>$candidate},'source inputs and publication both bound');
    is($copy->{predecessor}{selection},$member->{selection},'backlink identifies selection');
}
for my $bad ([$left],[$right,$left],[$left,{%$right,policy_digest=>'e' x 64}]) {
    put('batch',encode_json({%$batch,targets=>$bad}));
    ok(system($cli,@start)!=0,'replay cannot change the committed batch');
}
done_testing;
