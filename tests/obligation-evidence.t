#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use ObligationEvidence ();

my $source = 'a' x 40;
my $assigned = {map { $_=>1 } qw(a b c omitted)};
my $pass = {obligations=>[qw(a b c)],outcome=>'pass',detail=>'shared test'};
my $fail = {obligations=>['b'],outcome=>'fail',detail=>'counterexample'};
my $unknown = {obligations=>['c'],outcome=>'inconclusive',detail=>'timed out'};
sub report { encode_json({version=>1,observations=>[@_]}) }
sub history {
    my ($raw) = @_;
    return [
        {source=>'testing',destination=>'reviewing',operation_id=>'test',
            refs=>{candidate=>$source,report=>$raw}},
        {source=>'reviewing',destination=>'integrating',operation_id=>'review',
            refs=>{candidate=>$source,verdict=>'approved'}},
        {source=>'integrating',destination=>'done',operation_id=>'publish',instance=>'batch',sequence=>9,
            refs=>{candidate=>$source,integrated_commit=>$source,verification=>$raw}},
    ];
}
sub assess { ObligationEvidence::assessments($_[0],$source,$assigned) }
my $raw = report($pass,$fail,$unknown);
for my $negative ($raw,report($fail,$pass),report(undef,$fail),report($fail,{}),
    report({%$fail,detail=>undef}),report({%$fail,obligations=>[qw(other b)]})) {
    is(ObligationEvidence::publication_objection($negative,$assigned),
        'Combined verification reported failure for b','assigned failure survives other observations');
}
is(ObligationEvidence::publication_objection(report($fail,{%$fail,obligations=>[qw(c a b)]}),$assigned),
    'Combined verification reported failure for a, b, c','failed criteria listed once in stable order');
for my $other ('legacy',report(),report($pass),report($unknown),report({%$fail,obligations=>['other']}),
    encode_json({version=>2,observations=>[$fail]})) {
    ok(!ObligationEvidence::publication_objection($other,$assigned),'no explicit assigned failure');
}
my $result = assess(history($raw));
is_deeply([map { $result->{$_}{status} } qw(a b c)],[qw(satisfied unsatisfied unknown)],
    'one check can support multiple criteria, counterevidence takes precedence');
ok(!exists $result->{omitted},'manifest membership alone creates no assessment');
is_deeply($result->{b}{evidence},{
    policy=>'combined-verification-v1',instance=>'batch',sequence=>9,candidate=>$source,
    test=>'test',review=>'review',publication=>'publish',
    observations=>[{index=>0,outcome=>'pass',detail=>'shared test'},
                   {index=>1,outcome=>'fail',detail=>'counterexample'}],
},'assessment retains both sides of a conflict and all receipt identities');
is(assess(history(report($fail,$pass)))->{b}{status},'unsatisfied','later pass cannot hide failure');
for my $invalid ('all passed','{',report(),encode_json({version=>2,observations=>[$pass]}),
    encode_json({version=>JSON::PP::true,observations=>[$pass]}),
    report($pass,{%$fail,detail=>42}),report($pass,{%$fail,detail=>"bad\0detail"}),
    report($pass,{%$fail,outcome=>'passed'}),report($pass,{%$fail,detail=>' '}),
    report($pass,{%$fail,obligations=>['unassigned']}),report($pass,{%$fail,obligations=>[qw(b b)]})) {
    is_deeply(assess(history($invalid)),{},'unsupported or invalid report grants nothing');
}
for my $index (0..2) {
    my $edges = history($raw);
    $edges->[$index]{refs}{candidate} = 'b' x 40;
    is_deeply(assess($edges),{},"candidate mismatch on edge $index");
}
my $edges = history($raw);
$edges->[-1]{refs}{verification} = 'other report';
is_deeply(assess($edges),{},'publication must cite the same report');
$edges = history($raw);
$edges->[0]{refs}{report} = $edges->[-1]{refs}{verification} = 'legacy report';
unshift @$edges, @{history($raw)};
is_deeply(assess($edges),{},'older results cannot cover a newer attempt');
$edges = history($raw);
splice @$edges,2,0,{source=>'integrating',destination=>'integrating',refs=>{candidate=>$source}};
is_deeply(assess($edges),$result,'same-candidate publication retry preserves evidence');
$edges->[2]{refs}{candidate} = 'b' x 40;
is_deeply(assess($edges),{},'different candidate breaks the chain');
done_testing();
