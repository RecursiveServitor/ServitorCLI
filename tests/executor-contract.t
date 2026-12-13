#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use ExecutionResult ();

my $edges = [
    {name=>'offer',requires=>[qw(candidate notes)]},
    {name=>'review',requires=>[qw(candidate verdict)]},
];
my $outcomes = {ok=>'offer',checked=>'review',hold=>undef,executor_error=>undef};
my ($prompt,$schema) = ExecutionResult::contracts($edges,$outcomes,'offer');
is_deeply($prompt,{offer=>['notes'],review=>[qw(candidate verdict)]},
    'only managed submission omits the checkpoint candidate');
is_deeply($schema,{ok=>['notes'],checked=>[qw(candidate verdict)],hold=>[],executor_error=>[]},
    'provider schema uses outcomes and preserves retained results');
my (undef,$plain) = ExecutionResult::contracts($edges,$outcomes,undef);
is_deeply($plain->{ok},[qw(candidate notes)],'unmanaged submission still requires the original candidate');
eval { ExecutionResult::contracts($edges,{ok=>'missing'},undef) };
like($@,qr/Unknown transition missing for ok/,'unresolved outcomes fail during preparation');

my $data = {outcomes=>$outcomes,result_contract=>$schema};
sub accepts {
    my ($outcome,$refs) = @_;
    return scalar ExecutionResult::matches_outcome($data,{outcome=>$outcome,refs=>$refs});
}
ok(accepts('ok',{notes=>'n',extra=>'detail'}),'extra refs allowed');
ok(accepts('hold',{}),'null transition retains result');
ok(!accepts('ok',{}),'required ref missing');
ok(!accepts('checked',{verdict=>'passed'}),'candidate required on review');
ok(!accepts('ok',{notes=>[]}),'shape checked before membership');
ok(!accepts('executor_error',{}),'failure stays on recovery path');
ok(!accepts('undeclared',{}),'unknown outcome rejected');
$data->{result_contract} = {hold=>[]};
ok(!accepts('ok',{notes=>'n'}),'partial pinned schema cannot silently drop requirements');
delete $data->{result_contract};
ok(accepts('ok',{}),'local protocol without a provider schema retains outcome checks');
ok(!exists $data->{result_contract},'validation leaves the action unchanged');
done_testing();
