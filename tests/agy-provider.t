#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowCheck ();
use ExecutionResult ();

my $root = "$FindBin::Bin/..";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{HOME} = $dir;
local $ENV{PATH} = "$dir:$ENV{PATH}";
mkdir '.gemini' or die $!;
open my $mock,'>','agy' or die $!;
print {$mock} <<'SCRIPT';
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $event = decode_json(<STDIN>);
die "input" unless $event->{event} eq 'user' && $event->{message}{role} eq 'user';
my $text = $event->{message}{content};
my %args;
while (@ARGV) {
    my $name = shift;
    $args{$name} = $name =~ /^--(sandbox|no-server|disable-slash-commands)$/ ? 1 : shift;
}
die "flags" unless $args{'--sandbox'} && $args{'--no-server'} && $args{'--disable-slash-commands'}
    && $args{'--input-format'} eq 'stream-json' && $args{'--output-format'} eq 'stream-json'
    && $args{'--print'} eq '' && !exists $args{'--dangerously-skip-permissions'};
if (!$args{'--json-schema'}) {
    die "default model" unless $args{'--model'} eq 'gemini-4-neon-medium';
    print encode_json({event=>'result',result=>{status=>'SUCCESS',response=>$text}}),"\n";
    exit;
}
die "route" unless $args{'--model'} eq 'chosen' && $args{'--effort'} eq 'high';
die "schema" unless -s $args{'--json-schema'};
if ($ENV{SERVITOR_READ_ONLY} || $ENV{SERVITOR_RECOVERY}) {
    die "write allowed" if open my $fh,'>','forbidden';
}
my $refs = $text =~ /^invalid/ ? {} : {draft=>'ready'};
my $final = {status=>($text =~ /^error/ ? 'ERROR' : 'SUCCESS'),response=>'discarded text',
    structured_output=>{result=>{draft=>{refs=>$refs,extra_refs=>[]}}},
    usage=>{input_tokens=>12,output_tokens=>5,thinking_tokens=>3}};
print encode_json({event=>'step_update'}),"\n",encode_json({event=>'result',result=>$final}),"\n";
exit 7 if $text =~ /^failed/;
SCRIPT
close $mock or die $!;
chmod 0700,'agy' or die $!;
sub invoke { WorkflowCheck::command($_[0],"$root/providers/agy") }
my $long = 'x' x 150000;
my ($status,$out,$err) = invoke($long);
ok(!$status && $out eq "$long\n",'large prompt travels on stdin as one turn') or diag $err;
open my $file,'>','contract' or die $!;
print {$file} '{"draft":["draft"]}';
close $file or die $!;
local $ENV{SERVITOR_EXECUTOR_ROUTE} = '{"provider":"agy","model":"chosen","effort":"high"}';
local $ENV{SERVITOR_RESULT_CONTRACT} = "$dir/contract";
local $ENV{SERVITOR_RESULT_FILE} = "$dir/result";
local $ENV{SERVITOR_USAGE_FILE} = "$dir/usage";
($status,$out,$err) = invoke('test');
is($status,0,'explicit model and effort') or diag $err;
is_deeply(ExecutionResult::read_json('result'),{outcome=>'draft',refs=>{draft=>'ready'}},'only validated final result');
is_deeply(ExecutionResult::read_json('usage'),{input_tokens=>12,output_tokens=>5},'reported counters');
unlink 'result' or die $!;
for my $case (qw(error invalid failed)) {
    ($status,$out,$err) = invoke($case);
    ok($status && !-e 'result' && !length $out,"$case produces no result");
    is($status,7<<8,'preserve provider failure') if $case eq 'failed';
}
SKIP: {
    my ($check) = WorkflowCheck::command('','setpriv','--no-new-privs','--landlock-access','fs:write-file,truncate','true');
    skip 'requires setpriv with Landlock',2 if $check;
    for my $mode (qw(SERVITOR_READ_ONLY SERVITOR_RECOVERY)) {
        local $ENV{$mode} = 1;
        ($status,$out,$err) = invoke('probe');
        ok(!$status && !-e 'forbidden',"$mode denies checkout writes") or diag $err;
    }
}
done_testing;
