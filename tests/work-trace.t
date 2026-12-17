#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Digest::SHA;
use POSIX ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
local %ENV = (HOME=>$tmp,PATH=>'/usr/bin:/bin',XDG_STATE_HOME=>"$tmp/state");
chdir $tmp or die $!;
my $dir = "$tmp/state/servitor";
sub put {
    my ($path,$data) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($data) ? encode_json($data) : $data;
    close $fh or die $!;
}
sub invoke {
    my ($exit,@args) = @_;
    my $pid = open my $fh,'-|';
    die $! unless defined $pid;
    unless ($pid) {
        POSIX::close(0);
        open STDERR,'>',"$tmp/err" or die $!;
        exec $cli,@args or POSIX::_exit(127);
    }
    my @out = <$fh>;
    close $fh;
    if ($? != $exit << 8) {
        my $status = $?;
        open my $log,'<',"$tmp/err" or die $!;
        die "@args returned $status: ",<$log>;
    }
    return @out;
}
sub one {
    my @out = invoke(0,@_);
    die "@_ expected one JSON row" if @out != 1;
    return decode_json($out[0]);
}
sub instance { one(qw(trace --json --instance),$_[0]) }
sub work { one(qw(trace --work),$_[0]) }
sub snapshot {
    return {map {
        open my $fh,'<:raw',$_ or die $!;
        $_=>Digest::SHA->new(256)->addfile($fh)->hexdigest
    } glob("$dir/*.sqlite3")};
}

like(join('',invoke(0,qw(trace --help))),qr/--work/,'trace help');
is_deeply([invoke(2,qw(trace --work wrong))],[],'requires a pinned Work ref');
is_deeply([invoke(2,qw(trace --instance a --work b))],[],'reject ambiguous subjects');
is_deeply([invoke(2,qw(trace --instance a --json --json))],[],'reject duplicate flags');
is_deeply([invoke(44,qw(trace --instance absent))],[],'missing instance has empty stdout');
ok(!-e $dir,'empty read does not initialize storage');

put('body','Review the prototype');
my $spec = one(qw(telos spec publish --title Test --body-file body));
my @docs = qw(--instructions-file body --criteria-file body);
my $w = one(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1),@docs);
my $ref = $w->{ref};
one(qw(telos execution create --id test-run --ref),$ref);
one(qw(telos evidence add --id log --execution-id test-run --kind test --ref test.log));
my $input = one(qw(queue submit --ref input --provider local));
my $middle = one(qw(queue submit --ref middle --provider local --after),$input->{id});
my $dependent = one(qw(queue submit --ref),$ref,qw(--provider local --after),$middle->{id});
my $claim = one(qw(queue claim --id),$input->{id});
my $view = work($ref);
is($view->{work}{spec_ref},"telos:spec:$spec->{id}:1",'pinned Spec');
is($view->{executions}[0]{evidence}[0]{ref},'test.log','reference to original evidence');
is_deeply([map {$_->{id}} @{$view->{queue}}],[$input->{id},$middle->{id},$dependent->{id}],'follow transitive unmet inputs');
is_deeply($view->{queue}[1]{prerequisites},[{id=>$input->{id},state=>'claimed'}],'current prerequisite state');
unlike(encode_json($view),qr/\Q$claim->{token}\E/,'claim token stays private');
one(qw(queue fail --id),$input->{id},'--token',$claim->{token},'--reason','test failure');
$view = work($ref);
is($view->{queue}[0]{reason},'test failure','underlying failure explained');
is($view->{queue}[1]{next}{kind},'failed_prerequisite','failure distinct from unfinished work');
is_deeply($view->{queue}[2]{blockers},[$input->{id}],'dependent names the failed root through a pending item');
is($view->{queue}[2]{next}{actor},'servitor','queue failure never becomes an operator question');
my $revised = one(qw(telos work revise --id),$w->{id},qw(--expected 1),@docs);
is_deeply(work($revised->{ref})->{executions},[],'new revision gets no old evidence');
is(work($ref)->{work}{state},'superseded','old revision still inspectable');

one(qw(telos interview start --id intake --brief-file body --title Test));
one(qw(workflow transition apply --id intake --expected 0 --name ask --operation-id question --ref),'questions=Which scope?');
my $ask = instance('intake')->{visits}[0];
is_deeply($ask->{next},{actor=>'operator',kind=>'interview',prompt=>'Which scope?',actions=>['answer']},'current interview question and available action');
is($ask->{sequence},1,'answer targets the current visit');
put('reply','The CLI');
one(qw(telos interview answer --id intake --expected 1 --operation-id answer --answer-file reply));
ok(!instance('intake')->{visits}[0]{next},'superseded question gone');
one(qw(workflow transition apply --id intake --expected 2 --name propose --operation-id proposal --ref),'draft=New scope');
my $review = instance('intake')->{visits}[0]{next};
is_deeply($review->{actions},[qw(request-changes approve)],'draft review names available actions');
is($review->{draft_revision},one(qw(telos interview show --id intake))->{draft_revision},'review bound to exact draft');

put('flow',{initial=>'waiting',states=>[qw(waiting done failed)],terminal=>['done','failed'],transitions=>[
    {from=>'waiting',name=>'accept',to=>'done'}, {from=>'waiting',name=>'fail',to=>'failed'}]});
one(qw(workflow definition publish --id flow --file flow --expected 0));
for my $entry (['prototype',[]],['testing',[]],['middle',['testing']],['delivery',['middle','testing','prototype']]) {
    my ($id,$deps) = @$entry;
    one(qw(workflow instance start --id),$id,qw(--definition flow --revision 1),
        '--ref','dependencies='.encode_json($deps),'--ref',"work=$ref");
}
one(qw(workflow transition apply --id testing --expected 0 --name fail --operation-id failed));
put('question',{prompt=>'Does this prototype work for you?',choices=>[{id=>'yes',label=>'Yes',edge=>'accept'}]});
my $request = one(qw(workflow decision request --id prototype --expected 0 --file question));
one(qw(workflow definition publish --id flow --file flow --expected 1));
one('pause');
my $before = snapshot();
my $flow = instance('delivery');
is($flow->{visits}[0]{revision},1,'definition stays pinned after republish');
is($flow->{visits}[0]{next}{actor},'servitor','dependent defers to upstream records');
is_deeply([map {$_->{id}} @{$flow->{visits}[0]{blockers}}],[qw(prototype testing)],'two root blockers despite redundant path');
is(scalar @{$flow->{upstream}},3,'upstream record appears once');
my ($prototype) = grep {$_->{id} eq 'prototype'} @{$flow->{upstream}};
is($prototype->{next}{actor},'operator','explicit prototype feedback is an operator action');
is($prototype->{next}{decision_id},$request->{id},'answer binds to recorded request');
is($prototype->{next}{choices}[0]{id},'yes','recorded choices preserved');
ok($flow->{controller}{paused},'project pause shown independently');
is(scalar @{work($ref)->{visits}},4,'one pinned Work can participate in several workflows');
is_deeply(snapshot(),$before,'inspection leaves all four databases byte-identical');
put('response',{operation_id=>'accepted',expected=>0,choice=>'yes'});
one(qw(workflow decision respond --id),$request->{id},qw(--file response));
is_deeply([map {$_->{id}} @{instance('delivery')->{visits}[0]{prerequisites}}],[qw(middle testing)],'successful upstream removed');
ok(!instance('prototype')->{visits}[0]{next},'terminal visit cannot solicit stale feedback');
my $handoff = one(qw(workflow handoff register --id middle --sequence 0 --name verify --ref task --provider local --after),$input->{id});
my $item = one(qw(queue submit --ref task --provider local --after),$input->{id},'--key',$handoff->{submission_key});
one(qw(workflow handoff attach --key),$handoff->{submission_key},'--queue-id',$item->{id});
is_deeply(instance('middle')->{visits}[0]{queue_ids},[$item->{id}],'attached queue item visible without a controller action');
one(qw(workflow instance start --id manual --definition flow --revision 1));
$handoff = one(qw(workflow handoff register --id manual --sequence 0 --name check --ref independent --provider local --after),$input->{id});
$item = one(qw(queue submit --ref independent --provider local --after),$input->{id},'--key',$handoff->{submission_key});
one(qw(workflow handoff attach --key),$handoff->{submission_key},'--queue-id',$item->{id});
is(instance('manual')->{visits}[0]{next}{kind},'failed_prerequisite','failure on manually attached handoff');
one(qw(workflow transition apply --id manual --name accept --expected 0 --operation-id pin --ref),"work=$revised->{ref}");
is(work($revised->{ref})->{visits}[0]{id},'manual','Work bound by transition found');
is_deeply(instance('manual')->{queue},[],'older handoff cannot block a newer visit');
ok(!exists work($ref)->{work}{origin},'manual Work has no inferred request');
one(qw(telos execution create --id next-run --ref),$revised->{ref});
for my $id (qw(retained other)) {
    one(qw(telos evidence add --id),$id,qw(--execution-id next-run --kind test --ref),"$id.log");
}
my $accept = one(qw(telos work accept --id),$w->{id},qw(--expected 2 --evidence retained --rationale-file body));
is_deeply(instance('manual')->{work}{acceptance},{decided_at=>$accept->{decided_at},evidence_ids=>['retained']},
    'only selected evidence and recorded attribution on the accepted revision');
ok(!exists work($ref)->{work}{acceptance},'old Work cannot inherit the new revision decision');
system('sqlite3',"$dir/telos.sqlite3",'PRAGMA user_version=5') == 0 or die $!;
my $old = snapshot();
is(work($ref)->{executions}[0]{id},'test-run','prior schema remains inspectable');
is_deeply(snapshot(),$old,'trace cannot trigger migrations');
mkdir 'other' or die $!;
chdir 'other' or die $!;
is_deeply([invoke(44,qw(trace --instance delivery))],[],'unrelated project cannot see workflow');
is_deeply([invoke(44,qw(trace --work),$ref)],[],'unrelated project cannot see Work');
chdir '/' or die $!;
done_testing();
