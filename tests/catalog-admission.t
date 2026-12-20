#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use MIME::Base64 qw(encode_base64);
use Test::More;
use lib "$FindBin::Bin/../lib";
use AdmissionWait ();

for my $route (qw(direct profile)) {
    open my $probe,'-|','bash',"$FindBin::Bin/../docs/reviews/resumed-budget-probe.sh",$route or die $!;
    note($_) while <$probe>;
    ok(close($probe),"$route admission refreshes the prompt and executor context while preserving the launch and catalog");
}

# Recreate a parked launch with the same file header in both its pinned
# instructions and its appended failure evidence. Neither is a visit.
my $dir = tempdir(CLEANUP=>1);
local $ENV{SERVITOR_AUTHORIZATION_ID} = 'fund';
local $ENV{SERVITOR_EXECUTOR_REQUEST} = my $path = "$dir/launches/launch/request.json";
local $ENV{SERVITOR_CALLER_PROMPT} = "$dir/prompt";
delete local $ENV{SERVITOR_RECOVERY};
my $header = "\n\n[File: $path]\n";
my $visit = {launch_id=>'launch',authorization_id=>'fund',workflow_catalog=>{
    run=>{authorization_id=>'fund',revision=>1}}};
my $json = JSON::PP->new->canonical->utf8;
my $original = $json->encode($visit);
my $role = "Role$header$original\n";
my $evidence = "Failure$header$original\n";
my $input = "$role$header$original\n$evidence";
sub put {
    my ($name,$content) = @_;
    open my $fh,'>:raw',"$dir/$name" or die $!;
    print {$fh} $content or die $!;
    close $fh or die $!;
}
sub read_file {
    open my $fh,'<:raw',"$dir/$_[0]" or die $!;
    local $/;
    return <$fh>;
}
put('manifest',"format 2\nliteral ".encode_base64($role,'')."\nfile ".encode_base64($path,'').
    "\nliteral ".encode_base64($evidence,'')."\n");
put('input',$input);
my $render = AdmissionWait::catalog_renderer('launch','attempt');
eval { $render->({authorization_id=>'other'}) };
like($@,qr/Run mismatch/,'a mismatched Run cannot supply a balance');
is(read_file('input'),$input,'a rejected grant leaves the attempt untouched');
ok(!-e "$dir/request-attempt.json",'no context produced for a rejected grant');
my $balance = {authorization_id=>'fund',revision=>2};
$render->({authorization_id=>'fund',balance=>$balance});
$visit->{workflow_catalog}{run} = $balance;
is(read_file('input'),"$role$header".$json->encode($visit)."\n$evidence",
    'only the manifest attachment changes, even with duplicate headers');
is_deeply(decode_json(read_file('request-attempt.json')),$visit,'attempt context matches the attached visit');
done_testing;
