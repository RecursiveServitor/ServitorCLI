#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use POSIX qw(_exit);
use Digest::SHA qw(sha256_hex);

my $cli="$FindBin::Bin/../bin/servitor";
my $tmp=tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME}="$tmp/state";
END { chdir '/' }
sub project {
    my ($dir)=@_;
    system('git','init','-q',$dir)==0 or die;
    chdir $dir or die $!;
    mkdir '.servitor' or die $!;
}
sub put {
    my ($file,$content)=@_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref($content) ? encode_json($content) : $content;
    close $fh or die $!;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out=map { decode_json($_) } <$fh>;
    close $fh or die "Failed: @_";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }
sub artifact {
    my ($id)=@_;
    return {version=>1,id=>$id,
        definition=>{initial=>'check',states=>[qw(check done)],terminal=>['done'],
            transitions=>[{name=>'finish',from=>'check',to=>'done',requires=>[]}]},
        policy=>{states=>{check=>{executor=>'executor',outcomes=>{ok=>'finish'}}}}};
}
project("$tmp/main");
is(scalar rows(qw(project proposals)),0,'empty history before controller initialization');
put('spec','Deliver a report');
put('instructions','Improve verification');
put('criteria','Preserve correctness');
my $spec=one(qw(telos spec publish --title Reports --body-file spec));
my $work=one(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file instructions --criteria-file criteria));
my $registry={version=>1,workflows=>{delivery=>'live.json'}};
put('.servitor/workflows.json',$registry);
put('executor',"#!/bin/sh\ntouch launched\n");
chmod 0700,'executor' or die $!;
my $candidate=artifact('faster');
$candidate->{children}={review=>artifact('independent')};
put('live.json',artifact('original'));
put('candidate.json',$candidate);
put('judge.json',artifact('judge'));
my $request={operation_id=>'trial-1',work=>$work->{ref},selection=>'delivery',
    proposed=>'candidate.json',evaluator=>'judge.json',failure=>'Repeated checks',benefit=>'Less delay',
    cases=>{first=>{inputs=>{brief=>"r\x{e9}sum\x{e9}"},grants=>{edit=>JSON::PP::false}}}};
my @submit=qw(project propose --file request.json);
my @get=qw(project proposals --id trial-1);
put('request.json',$request);
{
    mkdir 'cut' or die $!;
    symlink "$FindBin::Bin/servitor-test-sqlite","cut/sqlite3" or die $!;
    my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
    local $ENV{PATH}="$tmp/main/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)}=($sqlite,'proposal_reply',"$tmp/cut");
    system($cli,@submit);
    ok(-f "$tmp/cut" && ($? & 127)==9,'interrupted after commit before response');
}
my $original=one(@get);
my $snapshot=$original->{snapshot};
is($snapshot->{work}{ref},$work->{ref},'exact Work revision');
is($snapshot->{work}{spec_body},'Deliver a report','original Spec available');
is_deeply($snapshot->{request},$request,'intent, inputs and grants round trip');
is($snapshot->{current}{artifact}{id},'original','active selection pinned');
is($snapshot->{proposed}{artifact}{children}{review}{id},'independent','child artifact pinned');
like($snapshot->{proposed}{policy}{children}{review}{states}{check}{executor_digest},qr/^[0-9a-f]{64}$/,'resolved child policy pinned');
is($snapshot->{evaluator}{artifact}{id},'judge','evaluator pinned separately');
is($original->{digest},sha256_hex(JSON::PP->new->canonical->utf8->encode($snapshot)),'digest covers complete snapshot');
ok(!-e 'launched','no executors started');
ok(!-e "$tmp/state/servitor/workflow.sqlite3",'no live definition installed');
is(scalar rows(qw(action list)),0,'no work dispatched');
for my $bad ({cases=>{}},{cases=>{x=>{inputs=>{}}}},{selection=>'unknown'},{adopt=>1}) {
    put('request.json',{%$request,operation_id=>'bad',%$bad});
    ok(system($cli,@submit)!=0,'incomplete inputs or extra authority rejected');
}
put('invalid.json',{%$candidate,definition=>{initial=>'missing'}});
put('request.json',{%$request,operation_id=>'bad',evaluator=>'invalid.json'});
ok(system($cli,@submit)!=0,'invalid evaluator definition rejected');
is(scalar rows(qw(project proposals)),1,'failed validation leaves no proposals');
my @pids;
for my $n (1,2) {
    put("race$n",{%$request,operation_id=>'race'});
    my $pid=fork() // die $!;
    if (!$pid) {
        open STDOUT,'>',"receipt$n" or _exit(1);
        exec $cli,qw(project propose --file),"race$n" or _exit(1);
    }
    push @pids,$pid;
}
for my $pid (@pids) {
    waitpid($pid,0);
    is($?,0,'concurrent submission succeeds');
}
my $race=one(qw(project proposals --id race));
for my $n (1,2) {
    open my $fh,'<',"receipt$n" or die $!;
    is_deeply(decode_json(scalar <$fh>),$race,'concurrent callers see the committed snapshot');
}
put('request.json',$request);
put('instructions','Different plan');
one(qw(telos work revise --id),$work->{id},qw(--expected 1 --instructions-file instructions --criteria-file criteria));
put('live.json',artifact('updated'));
unlink 'candidate.json','judge.json','executor';
is_deeply(one(@submit),$original,'retry after drift and missing files returns committed receipt');
put('request.json',{%$request,benefit=>'Changed'});
ok(system($cli,@submit)!=0,'operation ID cannot be rebound');
put('request.json',{%$request,operation_id=>'new'});
ok(system($cli,@submit)!=0,'new proposal must validate current files');
is(scalar rows(qw(project proposals)),2,'one proposal per distinct operation after restart and rejection');
is_deeply(one(@get),$original,'original is unchanged');
project("$tmp/other");
is(scalar rows(qw(project proposals)),0,'separate project cannot list history');
ok(system($cli,@get)!=0,'separate project cannot read receipt');
put('request.json',$request);
ok(system($cli,@submit)!=0,'cannot borrow another project Work');
done_testing();
