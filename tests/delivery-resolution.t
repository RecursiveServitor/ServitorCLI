#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib","$FindBin::Bin";
use JSON::PP;
use ProjectFixture;
use Test::More;
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local %ENV = (HOME=>$dir,PATH=>"$dir:/usr/bin:/bin",FIXTURE=>$dir,XDG_STATE_HOME=>"$dir/state");
chdir $dir or die $!;
my $json = JSON::PP->new->canonical;
sub read_json {
    open my $fh,'<:raw',$_[0] or die $!;
    local $/;
    return decode_json(<$fh>);
}
sub reject {
    my ($pattern,@args) = @_;
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@args);
    ok($code && !$out && $err =~ $pattern,"reject $pattern") or diag $err;
}
sub settle {
    for (1..80) {
        my $step = one('step');
        return if ($step->{status}//'') eq 'idle';
        die encode_json($step) if ($step->{event}//'') =~ /failed|recovery|blocked/;
    }
    die "Never settled";
}
sub brief {
    my ($id,$reply) = @_;
    put('interpret',$reply);
    put('brief',{id=>$id,title=>'Statement',brief=>'Show the total.'});
    one(qw(project brief --file brief));
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('atq',"#!/bin/sh\nprintf '1 now\\n'\n",1);
put('fixture',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
sub call {
    open my $pipe,'-|',$ENV{SERVITOR_CLI},@_ or die $!;
    local $/;
    my $out = <$pipe>;
    close $pipe or die "@_ failed";
    return decode_json($out);
}
my $ctx = call(qw(executor context));
my $base = $ctx->{initial_refs};
my $visit = $ctx->{visit};
my $result;
if ($visit eq 'interpret') {
    open my $in,'<',"$ENV{FIXTURE}/interpret" or die $!;
    $result = decode_json(<$in>);
} elsif ($visit eq 'draft') {
    $result = {outcome=>'propose',refs=>{draft=>$base->{intent}}};
} elsif ($visit eq 'design') {
    $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Show the total.'})}};
} elsif ($visit eq 'assess') {
    $result = {outcome=>'rest',refs=>{rationale=>'Await a verified result.'}};
} elsif ($visit eq 'write') {
    my $work = decode_json($base->{work_request}//'{}');
    if (($work->{kind}//'') eq 'investigation') {
        open STDIN,'<',"$ENV{FIXTURE}/sample" or die $!;
        $result = {outcome=>'submitted',refs=>{candidate=>call(qw(executor put))->{ref}}};
    } else {
        $result = {outcome=>'blocked',refs=>{gap=>'Writer unavailable.'}};
    }
} elsif ($visit eq 'review') {
    my $report = {version=>1,spec=>$base->{spec},candidate=>$ctx->{refs}{candidate},
        requested_work=>$base->{requested_work},work_digest=>$ctx->{delivery_check}{work_digest},
        observations=>[{obligations=>$ctx->{delivery_check}{obligations},entities=>['total'],
            outcome=>'pass',detail=>'The final sum is 42.'}]};
    $result = {outcome=>'verified',refs=>{verification=>encode_json($report)}};
} else { die $visit }
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
put('sample','Total 42');
one(qw(init --provider mock --executable fixture --subscription));
my $path = '.servitor/workflows.json';
my $registry = read_json($path);
my $file = '.servitor/examples/document-delivery.json';
my $flow = read_json($file);
$flow->{policy}{states}{write}{outcomes}{blocked} = 'stop';
push @{$flow->{definition}{transitions}},{from=>'write',name=>'stop',to=>'unresolved',requires=>['gap']};
put($file,$flow);
$registry->{workflows}{implementation} = $file;
put($path,$registry);
my $quote = 'Show the total.';
my $contract = {id=>'total',kind=>'feature',operator=>$quote,depends_on=>[],technical=>[]};
brief('first',{outcome=>'ready',refs=>{intent=>$quote,basis=>'Brief',deliverables=>'Statement',
    authority=>'{"version":1,"decisions":[],"technical":[]}',
    contracts=>$json->encode({version=>1,entities=>[$contract],retired=>[]})}});
my $decision = until_event('decision_requested')->{decision};
my $review = one(qw(workflow decision show --id),$decision);
put('yes',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>'sign',choice=>'approve'});
one(qw(workflow decision respond --id),$decision,qw(--file yes));
settle();
my $first = one(qw(project deliveries))->{workflows}[0];
is($first->{blocked}{reason},'Writer unavailable.','report explains the original stop');
is_deeply($first->{required}{obligations},[qw(coverage constraints)],'pinned requirements');
for my $kind (qw(correction investigation)) {
    my $request = {kind=>$kind,quote=>$quote,basis=>'The expected total is missing.',
        instructions=>'Check the original total.',criteria=>'Compare with 42.',entities=>['total']};
    brief($kind,{outcome=>'work',refs=>{request=>$json->encode($request)}});
    settle();
}
my @works = rows(qw(telos work list));
my ($fix,$proof) = map { my $kind = $_; grep { $_->{work_request}{kind} eq $kind } @works } qw(correction investigation);
my $report = one(qw(project deliveries));
my ($source) = grep { $_->{status} eq 'verified' } @{$report->{workflows}};
my ($target) = grep { ($_->{requested_work}//'') eq $fix->{ref} } @{$report->{workflows}};
my $action = $source->{checks}[-1]{action};
my @resolve = (qw(project resolve-delivery --instance),$target->{instance},'--verification',$action);
reject(qr/No matching accepted/,@resolve);
put('why',"Vérifié avec le total de 42.\n");
my @authority = qw(--authority review --rationale-file why);
one(qw(telos work accept --id),$proof->{id},qw(--expected 1 --verified-delivery),@authority);
my $preview = one(@resolve);
is($preview->{scope}{requested_work},$fix->{ref},'target request');
is($preview->{scope}{verification}{requested_work},$proof->{ref},'separate verification request');
is($preview->{coverage}[0]{pins}[0]{id},'total','preview includes observation pins');
is(one(qw(project deliveries))->{status},'incomplete','preview alone gives no credit');
reject(qr/Supply --authority/,@resolve,'--accept',$preview->{digest});
reject(qr/digest mismatch/,@resolve,'--accept','wrong',@authority);
my @accept = (@resolve,'--accept',$preview->{digest},@authority);
# Fault injection is confined to this fixture's disposable ledgers.
# Restore each record before checking the next independent condition.
sub change {
    my ($store,$sql) = @_;
    system('sqlite3',"state/servitor/$store.sqlite3",$sql) == 0 or die $!;
}
my $where = "WHERE instance='$target->{instance}'";
my $policy = 'UPDATE instance_policy SET policy=';
my $rule = '$.states.review.delivery_check';
change('servitor',"${policy}json_set(policy,'$rule.obligations[1]','other') $where");
reject(qr/No matching accepted/,@accept);
change('servitor',"${policy}json_set(policy,'$rule.obligations[1]','constraints') $where");
my $path_to_output = '$.transition.refs.candidate';
change('servitor',"UPDATE actions SET data=json_set(data,'$path_to_output','different') $where");
reject(qr/No matching accepted/,@accept);
change('servitor',"UPDATE actions SET data=json_remove(data,'$path_to_output') $where");
change('servitor',"UPDATE actions SET data=json_set(data,'$path_to_output','$source->{deliverable}{ref}') $where");
reject(qr/digest mismatch/,@accept);
change('servitor',"UPDATE actions SET data=json_remove(data,'$path_to_output') $where");
is_deeply(one(@resolve),$preview,'only the exact preview still matches');
put('blank'," \n");
reject(qr/nonempty rationale/,@resolve,'--accept',$preview->{digest},qw(--authority reviewer --rationale-file blank));
{
    local $ENV{SERVITOR_RUN_ID} = 'not-operator';
    reject(qr/operator context/,@accept);
}
my ($left,$right) = concurrent(@accept);
is_deeply($left,$right,'concurrent decisions converge');
is($left->{decision}{rationale},"Vérifié avec le total de 42.\n",'authority rationale preserved');
put('why','Changed');
reject(qr/delivery_resolution_conflict/,@accept);
is(one(qw(project deliveries))->{status},'incomplete','original selection still outstanding');
my @original = (qw(project resolve-delivery --instance),$first->{instance},'--verification',$action);
reject(qr/digest mismatch/,@original,'--accept',$preview->{digest},@authority);
one(@original,'--accept',one(@original)->{digest},@authority);
my $done = one(qw(project deliveries));
is($done->{status},'verified','all selections accounted for');
is(scalar(grep { $_->{covered_by} && $_->{status} eq 'incomplete' && !@{$_->{checks}} } @{$done->{workflows}}),
    2,'both original gaps preserved');
is(one(qw(project deliverable))->{instance},$source->{instance},'only the verified source is retrievable');
reject(qr/verified result from every selection/,qw(telos work accept --id),$fix->{id},qw(--expected 1 --verified-delivery),@authority);
change('telos',"DELETE FROM acceptance_evidence WHERE evidence_id='delivery-$action'");
is(one(qw(project deliveries))->{status},'incomplete','missing evidence reopens the gap');
reject(qr/No matching accepted/,@accept);
change('telos',"INSERT INTO acceptance_evidence VALUES('$proof->{id}','delivery-$action')");
is(one(qw(project deliveries))->{status},'verified','restoring the exact evidence restores applicability');
one(qw(telos work supersede --id),$fix->{id},qw(--expected 1));
my $changed = one(qw(project deliveries));
is($changed->{status},'incomplete','withdrawn target reopens publication');
my ($stale) = grep { $_->{instance} eq $target->{instance} } @{$changed->{workflows}};
ok($stale->{resolution} && !$stale->{covered_by},'decision stays visible after invalidation');
done_testing;
