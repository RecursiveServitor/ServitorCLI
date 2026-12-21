#!/usr/bin/env perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;

my $tmp = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME} = "$tmp/state";
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
require DeliveryEvidence;
require ProjectDeliveries;

system(qw(git init -q)) == 0 or die;
system(qw(git -c user.email=test@example.org -c user.name=test commit -qm base --allow-empty)) == 0 or die;
chomp(my $oid = qx(git rev-parse HEAD));
my $rule = {kind=>'git_commit',obligations=>['output'],followups=>1};
my $states = {implement=>{},review=>{delivery_check=>$rule}};
my $spec = 'telos:spec:trial:1';
my $verification = encode_json({version=>1,spec=>$spec,candidate=>$oid,
    observations=>[{obligations=>['output'],outcome=>'pass',detail=>'Independent probe'}]});
sub submission {
    my ($raw,$change) = @_;
    my $refs = {candidate=>$oid,test_run=>$raw};
    my $edge = {source=>'implement',operation_id=>'submitted',sequence=>1,refs=>$refs};
    my $action = {state=>'applied',sequence=>0,data=>{visit=>'implement',result=>{refs=>{%$refs}}}};
    my $data = {history=>[$edge],delivery_check=>$rule,visit=>'review',prompt=>'Check.',
        initial_refs=>{spec=>$spec},outcomes=>{verified=>'close',repair=>'return',incomplete=>'repeat',unresolved=>'end'},
        result=>{outcome=>'verified',refs=>{verification=>$verification}}};
    $change->($data,$action) if $change;
    DeliveryEvidence::bind_submission($data,$states,sub { $_[0] eq 'submitted' ? $action : undef });
    return $data;
}

my $text = "Commit $oid\n./check\n\x{2713} exit 0\n";
my $digest = sha256_hex(encode_utf8($text));
my $report = submission($text)->{delivery_check}{test_run};
is_deeply($report,{candidate=>$oid,action=>'submitted',ref=>"sha256:$digest",bytes=>length(encode_utf8($text))},
    'UTF-8 bytes bound to commit and submission');
ok(!exists $rule->{test_run},'shared policy unaffected');
my $bound = submission($report->{ref});
is_deeply($bound->{delivery_check}{test_run},$report,'stored reference resolves to the same bytes');
my $receipt = DeliveryEvidence::assess($bound)->{delivery_receipt};
is($receipt->{status},'verified','valid review accepted');
is($receipt->{verification},$verification,'review preserved separately');
is_deeply($receipt->{test_run},$report,'controller records the implementation report');
for my $bad ('/etc/passwd','../report','report.txt','file:///tmp/report','logs/report','sha256:oops',
        'sha256:'.('0' x 64),'   ') {
    my $data = submission($bad);
    delete $data->{result}; # the controller skips dispatch
    my $reject = DeliveryEvidence::assess($data);
    is($reject->{edge},'return',"repair for unusable report [$bad]");
    ok(!$reject->{provider_result} && !$reject->{delivery_receipt}{test_run},'no invented evidence');
}
for my $edit (
    sub { $_[1]{state}='running' },
    sub { $_[1]{sequence}++ },
    sub { $_[1]{data}{visit}='other' },
    sub { $_[1]{data}{result}{refs}{candidate}='b' x 40 },
    sub { $_[1]{data}{result}{refs}{test_run}='Different' },
    sub { $_[0]{history}[0]{operation_id}='external' },
    sub { push @{$_[0]{history}},{source=>'review',refs=>{candidate=>'a' x 40}} },
    sub { push @{$_[0]{history}},map { +{source=>'review',refs=>{candidate=>$_}} } ('a' x 40,$oid) }
) {
    ok(submission($text,$edit)->{test_run_gap},'reject mismatched submission provenance');
}
my $fresh = submission($text,sub {
    my ($data) = @_;
    $data->{refs} = {test_run=>$text};
    push @{$data->{history}},{source=>'implement',sequence=>2,operation_id=>'other',refs=>{candidate=>$oid}};
});
ok(!$fresh->{delivery_check}{test_run} && !$fresh->{test_run_gap},
    'a new submission of the same commit without a report cannot inherit an older one');

my $child = {id=>'execution',sequence=>2,terminal=>1,outcome=>'succeeded'};
my $checks = [{%$receipt,sequence=>2}];
my $path = ExecutorArtifact::directory()."/$digest";
open my $out,'>:raw',$path or die $!;
print {$out} 'altered';
close $out or die $!;
{
    local $bound->{delivery_check}{timeout_retries} = 1;
    local $bound->{failure} = {timed_out_after_seconds=>3,reason=>'Review timed out'};
    local $bound->{result} = {outcome=>'incomplete',refs=>{gap=>'Missing verification result. Review timed out'}};
    my $lost = DeliveryEvidence::assess($bound)->{delivery_receipt};
    is($lost->{status},'unresolved','a timeout cannot authorize a repeat against a corrupt report');
    like($lost->{gap},qr/missing or corrupt/,'preserve the repair reason');
    is($lost->{timeout}{repeats_used},0,'no timeout repeat consumed');
    local $bound->{delivery_check}{timeout_retries} = 0;
    my $exhausted = DeliveryEvidence::assess($bound)->{delivery_receipt};
    is($exhausted->{status},'unresolved','exhaustion still stops the delivery');
    like($exhausted->{gap},qr/missing or corrupt/,'exhaustion preserves the integrity finding');
}
my $changed = DeliveryEvidence::assess($bound)->{delivery_receipt};
is($changed->{status},'repair','alteration during review prevents verification');
is_deeply($changed->{observations},$receipt->{observations},'independent findings survive');
ok(submission($report->{ref})->{test_run_gap},'corrupt reference rejected at dispatch');
is(ProjectDeliveries::member($child,{},$checks)->{status},'incomplete','current delivery detects corruption');
is(ProjectDeliveries::member($child,{},$checks,undef,1)->{status},'verified','original decision preserved');
unlink $path or die $!;
like(ProjectDeliveries::member($child,{},$checks)->{gap},qr/test report/,'missing report visible');
open my $target,'>:raw','identical' or die $!;
print {$target} encode_utf8($text);
close $target or die $!;
symlink "$tmp/identical",$path or die $!;
ok(!eval { ExecutorArtifact::artifact($digest); 1 },'reject artifact symlinks even with matching content');
done_testing;
