#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP;
use ObligationEvidence ();
use Actualization ();

my $assigned={output=>1,other=>1};
my $fail={outcome=>'fail',detail=>'wrong combined output',obligations=>['output'],
    regression=>{command=>'perl consumer.pl',expected=>'alpha',actual=>'wrong'}};
sub report { encode_json({version=>1,observations=>[@_]}) }
sub extract_checks { ObligationEvidence::counterexamples(report(@_),$assigned) }
my $checks=extract_checks($fail);
is_deeply($checks,[{obligation=>'output',%{$fail->{regression}}}],'pin original command, expected and actual output');
for my $invalid ({regression=>undef},{regression=>{%{$fail->{regression}},actual=>'alpha'}},
    {regression=>{%{$fail->{regression}},command=>' '}},{obligations=>['unknown']},{outcome=>'inconclusive'}) {
    ok(!extract_checks({%$fail,%$invalid}),'insufficient or unassigned evidence cannot start repair');
}
ok(!extract_checks($fail,undef),'malformed sibling prevents granting work');
my $pass={%$fail,outcome=>'pass',regression=>{%{$fail->{regression}},actual=>'alpha'}};
sub objection { ObligationEvidence::regression_objection(report(@_),$assigned,$checks) }
ok(!objection($pass),'matching pass satisfies counterexample');
for my $invalid ({regression=>undef},{regression=>{%{$pass->{regression}},command=>'different'}},
    {regression=>{%{$pass->{regression}},expected=>'wrong',actual=>'wrong'}},
    {regression=>$fail->{regression}},{obligations=>['other']},{outcome=>'inconclusive'}) {
    ok(objection({%$pass,%$invalid}),'mismatched or missing regression cannot publish');
}
ok(objection($pass,$fail),'counterevidence overrides a matching pass');
my $both=extract_checks($fail,{%$fail,regression=>{%{$fail->{regression}},command=>'second'}});
ok(ObligationEvidence::regression_objection(report($pass),$assigned,$both),'all counterexamples must pass');
my $artifact=ProjectWorkflows::artifact('builtin:telos-delivery');
my $op=$artifact->{subscriptions}[0]{prepare};
my $states=$artifact->{policy}{states};
ok(!Actualization::repair_digest($op,$states),'bundled repair is disabled by default');
$op->{repair}=JSON::PP::true;
my $digest=Actualization::repair_digest($op,$states);
my $refs={admission=>'a',delivery_selection=>'delivery',target=>$op->{target},repair_digest=>$digest};
my $cfg={mode=>'approved-specs',selection=>'delivery',target=>$op->{target}};
ok(!Actualization::authorized_policy($cfg,$refs),'revoked grant cannot continue');
$cfg->{repair_digest}=$digest;
ok(Actualization::authorized_policy($cfg,$refs),'unchanged grant can continue');
$states->{repairing}{provider}='other';
$cfg->{repair_digest}=Actualization::repair_digest($op,$states);
ok(!Actualization::authorized_policy($cfg,$refs),'changing writer cannot inherit permission');
my $repo=tempdir(CLEANUP=>1);
chdir $repo or die $!;
END { chdir '/' }
sub git { Actualization::git(@_) // die "git @_" }
git(qw(init -q));
git(qw(config user.name Fixture));
git(qw(config user.email fixture@example.test));
git(qw(commit -qm original --allow-empty));
my $original=git(qw(rev-parse HEAD));
git(qw(commit -qm unchanged --allow-empty));
like(Actualization::replacement_objection($original,git(qw(rev-parse HEAD))),qr/did not change/,
    'new commit ID with identical tree cannot publish');
open my $f,'>','output' or die $!;
print {$f} 'correct';
close $f;
git(qw(add output));
git(qw(commit -qm replacement));
my $replacement=git(qw(rev-parse HEAD));
ok(!Actualization::replacement_objection($original,$replacement),'changed descendant can proceed');
like(Actualization::replacement_objection($replacement,$original),qr/history/,'rollback cannot masquerade as repair');
done_testing();
