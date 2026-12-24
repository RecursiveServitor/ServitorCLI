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
    $args{$name} = $name =~ /^--(sandbox|no-server|disable-slash-commands|dangerously-skip-permissions)$/ ? 1 : shift;
}
die "flags" unless $args{'--sandbox'} && $args{'--no-server'} && $args{'--disable-slash-commands'}
    && $args{'--input-format'} eq 'stream-json' && $args{'--output-format'} eq 'stream-json'
    && $args{'--print'} eq '';
if ($text =~ /^implement/) {
    die "missing tool approval" unless $args{'--dangerously-skip-permissions'};
    die "unexpected allow-list" if exists $args{'--settings'};
    open my $inside,'>','implemented' or die "checkout: $!";
    close $inside or die $!;
    die "write outside checkout" if open my $outside,'>','../outside';
} elsif ($text =~ /^(?:telos|planning)/) {
    die "planning tool approval" unless $args{'--dangerously-skip-permissions'} && !exists $args{'--settings'};
} else {
    die "unexpected tool approval" if exists $args{'--dangerously-skip-permissions'};
}
if (!$args{'--json-schema'}) {
    die "default model" unless $args{'--model'} eq 'gemini-4-neon-medium';
    print encode_json({event=>'result',result=>{status=>'SUCCESS',response=>$text}}),"\n";
    exit;
}
die "route" unless $args{'--model'} eq 'chosen' && $args{'--effort'} eq 'high';
die "schema" unless -s $args{'--json-schema'};
if ($ENV{SERVITOR_READ_ONLY} || $ENV{SERVITOR_RECOVERY}) {
    die "write allowed" if open my $fh,'>','forbidden';
    my $permissions = decode_json($args{'--settings'} // '{}')->{permissions}{allow} // [];
    my $actual = join ' ',@$permissions;
    my $expected = $text =~ /^review/ ? 'command(bash) command(git) command(node) command(servitor)' : '';
    die "unexpected terminal settings: $actual" unless $actual eq $expected;
    die "staging grant" if defined $ENV{SERVITOR_TEST_RUN_DIR};
}
my $refs = $text =~ /^invalid/ ? {} : {draft=>'ready'};
my $final = {status=>($text =~ /^error/ ? 'ERROR' : 'SUCCESS'),response=>'discarded text',
    structured_output=>{result=>{draft=>{refs=>$refs,extra_refs=>[]}}},
    usage=>{input_tokens=>12,output_tokens=>5,thinking_tokens=>3}};
print encode_json({event=>'step_update',step_update=>{usage=>{input_tokens=>999}}}),"\n";
exit 7 if $text =~ /^nofinal/;
$final->{usage}{output_tokens} = -1 if $text =~ /^badcount/;
delete $final->{usage}{output_tokens} if $text =~ /^partial/;
print encode_json({event=>'result',result=>$final}),"\n";
if ($text =~ /^duplicate/) {
    $final->{usage}{input_tokens} = 100;
    print encode_json({event=>'result',result=>$final}),"\n";
}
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
    unlink 'usage' or die $!;
    ($status,$out,$err) = invoke($case);
    ok($status && !-e 'result' && !length $out,"$case produces no result");
    is($status,7<<8,'preserve provider failure') if $case eq 'failed';
}
is_deeply(ExecutionResult::read_json('usage'),{input_tokens=>12,output_tokens=>5},'failed exit retains reported usage');
unlink 'usage' or die $!;
for my $case (qw(nofinal badcount)) {
    ($status,$out,$err) = invoke($case);
    ok($status && !-e 'usage' && !-e 'result',"$case leaves no speculative counts or answer");
}
($status,$out,$err) = invoke('duplicate');
ok($status && !-e 'result','reject duplicate final events');
is_deeply(ExecutionResult::read_json('usage'),{input_tokens=>12,output_tokens=>5},'duplicate cannot overwrite first receipt');
unlink 'usage' or die $!;
($status,$out,$err) = invoke('partial');
is_deeply(ExecutionResult::read_json('usage'),{input_tokens=>12},'do not invent missing token counts');
SKIP: {
    my ($check) = WorkflowCheck::command('','setpriv','--no-new-privs','--landlock-access','fs:write-file,truncate','true');
    skip 'requires setpriv with Landlock',12 if $check;
    local $ENV{SERVITOR_EXECUTOR_ROUTE} = encode_json({model=>'chosen',effort=>'high',git_write=>JSON::PP::true});
    local $ENV{SERVITOR_EXECUTOR_REQUEST} = "$dir/visit";
    local $ENV{SERVITOR_TEST_RUN_DIR} = "$dir/inherited";
    for my $fixture (
        ['workspace',{initial_refs=>{brief=>'prompt'}}],
        ['planning',{initial_refs=>{project_id=>'local'}}],
        ['telos',{initial_refs=>{project_id=>'local'},definition=>'telos-'.('a' x 24)}],
        ['telos',{initial_refs=>{project_id=>'local'},definition=>'telos-interview'}],
        ['planning',{initial_refs=>{project_id=>'local'},definition=>'telos-work-'.('a' x 24)}],
        ['planning',{workflow_catalog=>{},definition=>'setup-'.('a' x 24)}],
        ['review',{definition=>'telos-'.('a' x 24),initial_refs=>{project_id=>'local'},delivery_check=>{kind=>'git_commit'}}],
    ) {
        local $ENV{SERVITOR_READ_ONLY} = 1;
        open my $visit,'>','visit' or die $!;
        print {$visit} encode_json($fixture->[1]);
        close $visit or die $!;
        ($status,$out,$err) = invoke($fixture->[0]);
        ok(!$status && !-e 'forbidden',"$fixture->[0] command policy and write restrictions") or diag $err;
    }
    open my $recovery,'>','visit' or die $!;
    print {$recovery} encode_json({definition=>'telos-'.('a' x 24),initial_refs=>{project_id=>'local'}});
    close $recovery or die $!;
    {
        local $ENV{SERVITOR_RECOVERY} = 1;
        ($status,$out,$err) = invoke('probe');
        ok(!$status && !-e 'forbidden','Telos recovery keeps restricted tools and checkout') or diag $err;
    }
    delete $ENV{SERVITOR_EXECUTOR_REQUEST};
    {
        mkdir 'checkout' or die $!;
        mkdir 'checkout/.git' or die $!;
        chdir 'checkout' or die $!;
        ($status,$out,$err) = invoke('implement');
        ok(!$status && -f 'implemented' && !-e '../outside',
            'Git implementation auto-approves tools inside the write sandbox') or diag $err;
        unlink 'implemented' or die $!;
        local $ENV{SERVITOR_RESULT_CONTRACT};
        local $ENV{SERVITOR_EXECUTOR_ROUTE} = '{"git_write":true}';
        ($status,$out,$err) = invoke('implement');
        ok(!$status && -f 'implemented' && !-e '../outside',
            'scheduled Git implementation keeps the same sandbox without a result contract') or diag $err;
        chdir $dir or die $!;
    }
    for my $mode (qw(SERVITOR_READ_ONLY SERVITOR_RECOVERY)) {
        local $ENV{$mode} = 1;
        ($status,$out,$err) = invoke('probe');
        ok(!$status && !-e 'forbidden',"$mode denies checkout writes") or diag $err;
    }
}
done_testing;
