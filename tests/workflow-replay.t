#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use WorkflowReplay ();

my $case = {inputs=>{brief=>'Explain the result'},grants=>{edit=>0}};
my %args = (
    case=>$case, runner=>{id=>'fixture-v1'},
    current=>{style=>'long'}, proposed=>{style=>'short'},
    run=>sub {
        my ($runner,$policy,$copy) = @_;
        my $grant = $copy->{grants}{edit};
        $copy->{grants}{edit} = 1;
        return {text=>delete $policy->{style},grant=>$grant};
    },
    evaluator=>{prefer=>'short'},
    evaluate=>sub {
        my ($policy,$pair) = @_;
        my $style = delete $pair->{proposed}{result}{text};
        return {selected=>$style eq $policy->{prefer} ? 'proposed' : 'current'};
    },
);
my $receipt = WorkflowReplay::compare(%args);
my $pair = $receipt->{pair};
is($case->{grants}{edit},0,'caller retains original grants');
is($pair->{proposed}{result}{grant},0,'current run cannot change proposed grants');
is($pair->{current}{policy}{style},'long','execution cannot rewrite policy');
is($pair->{proposed}{result}{text},'short','evaluation cannot rewrite result');
is($receipt->{assessment}{selected},'proposed','fixture can prefer the proposal');
my $other = WorkflowReplay::compare(%args,evaluator=>{prefer=>'long'});
is($other->{assessment}{selected},'current','another evaluator may disagree');
is($other->{pair_digest},$receipt->{pair_digest},'same comparison evidence');
is_deeply(decode_json(encode_json($receipt)),$receipt,'portable receipt');
for my $change (
    {case=>{%$case,grants=>{edit=>1}}},
    {case=>{%$case,inputs=>{brief=>'Explain in detail'}}},
    {proposed=>{style=>'medium'}},
    {runner=>{id=>'fixture-v2'}},
) {
    isnt(WorkflowReplay::compare(%args,%$change)->{pair_digest},$receipt->{pair_digest},
        'changed replay facts have distinct identities');
}
for my $bad (
    {case=>{inputs=>{}}},
    {proposed=>{}},
    {run=>sub { return undef }},
    {evaluate=>sub { return {} }},
    {run=>sub { die "Interrupted\n" }},
) {
    ok(!eval { WorkflowReplay::compare(%args,%$bad); 1 },'incomplete comparison returns no receipt');
}
my $calls = 0;
my %options = (a=>{style=>'short'},b=>{style=>'long'});
my %many = (%args,proposals=>\%options,run=>sub {
    my ($runner,$policy,$copy) = @_;
    $options{b}{style} = 'changed';
    return {text=>$policy->{style},invocation=>++$calls};
});
delete $many{proposed};
my $receipts = WorkflowReplay::compare_many(%many);
is($calls,3,'one baseline and two alternatives');
is_deeply($receipts->{a}{pair}{current},$receipts->{b}{pair}{current},'same observed baseline');
is($receipts->{b}{pair}{proposed}{result}{text},'long','alternatives frozen before execution');
$receipts->{a}{pair}{current}{result}{text} = 'edited';
$receipts->{a}{evaluator}{prefer} = 'edited';
is($receipts->{b}{pair}{current}{result}{text},'long','receipts do not alias baseline');
is($receipts->{b}{evaluator}{prefer},'short','receipts do not alias evaluator');
for my $invalid ({},{a=>{style=>'short'},b=>{}}) {
    ok(!eval { WorkflowReplay::compare_many(%many,proposals=>$invalid); 1 },'invalid proposal set rejected');
}
is($calls,3,'validate every proposal before any invocation');
done_testing();
