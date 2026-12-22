#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use lib "$FindBin::Bin";
use ProjectFixture;
use WorkflowCheck ();
use ResourceConfig ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
my $sqlite = install_fixture();
sub reject {
    my ($why,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(project init),@args);
    ok($status && !length $out && $err =~ $why,"@args rejected") or diag $out,$err;
}
one(qw(workspace init --name lab --provider interviewer --executable interviewer --subscription));
my @source = qw(workspace telos --name lab --id payouts);
my $draft = one(@source,'Help with receipts');
my @from = qw(--workspace lab --from payouts);
my @route = qw(--provider writer --executable writer --subscription);
my @init = ('Ledger',@from,@route,qw(--setup-timeout-seconds 150 --setup-timeout-retries 1));
reject(qr/Save the Workspace brief/,@init);
ok(!-e 'Ledger' && !-e 'Ledger.Specification.git','no output for unsaved draft');
my $saved = one(@source,'--expected',$draft->{sequence},'--save');
for my $args (
    [qw(--verification-timeout-retries 0)],
    [qw(--verification-timeout-seconds 0)],
    [qw(--verification-timeout-seconds 1000000000)],
    [qw(--verification-timeout-seconds 1 --verification-timeout-retries 1000000000)],
    [qw(--verification-timeout-seconds 1 --verification-timeout-retries -1)],
) {
    reject(qr/verification-timeout/,'InvalidVerification',@from,@route,@$args);
    ok(!-e 'InvalidVerification' && !-e 'InvalidVerification.Specification.git','no partial creation');
}
for my $retries (undef,0,999999999) {
    my $name = 'Verification'.($retries//'Omitted');
    my @args = ($name,@from,@route,qw(--verification-timeout-seconds 999999999),
        (defined $retries ? ('--verification-timeout-retries',$retries) : ()));
    my $expected = {attempt_timeout_seconds=>999999999,
        (defined $retries ? (timeout_retries=>$retries) : ())};
    my $created = one(qw(project init),@args);
    is_deeply($created->{verification},$expected,'creation reports verification policy');
    is_deeply(ResourceConfig::read_object("$name/.servitor/workflows.json")->{verification},$expected,'creation persists policy');
    is_deeply(one(qw(project init),@args),$created,'matching creation replay');
    reject(qr/conflicts/,$name,@from,@route,qw(--verification-timeout-seconds 999999999),
        (defined $retries ? () : qw(--verification-timeout-retries 0)));
    if (defined $retries && $retries == 0) {
        my $file = "$name/.servitor/workflows.json";
        my $registry = ResourceConfig::read_object($file);
        $registry->{verification} = {attempt_timeout_seconds=>30,timeout_retries=>2};
        put($file,$registry);
        is_deeply(one(qw(project init),@args),$created,'completed replay reports original verification policy');
        is_deeply(ResourceConfig::read_object($file),$registry,'completed replay preserves edited verification policy');
    }
}
reject(qr/Usage/,'Ledger',@from);
reject(qr/Invalid Project name/,'../outside',@from,@route);
reject(qr/Usage/,'Ledger',@from,qw(--provider writer --executable writer));
mkdir 'Taken.Specification.git' or die $!;
put('Taken.Specification.git/user','unchanged');
reject(qr/already exists/,'Taken',@from,@route);
ok(!-e 'Taken' && -f 'Taken.Specification.git/user','unrelated specification repository retained');
mkdir 'Existing' or die $!;
reject(qr/local directory/,'Existing',@from,@route);
symlink 'Existing','Link' or die $!;
reject(qr/local directory/,'Link',@from,@route);
ok(!-e 'Existing/.git','existing directories and links untouched');

# Interrupt actual SQLite writers after COMMIT, before they can return their
# receipts. Retry one creation across both cuts and race two final replays.
for my $cut (['telos.sqlite3','INSERT INTO specification_targets'],['workflow.sqlite3','CREATE TEMP TABLE new_instance']) {
    local @ENV{qw(PATH SQLITE DB_SUFFIX MATCH)} = ("$dir/cut:$ENV{PATH}",$sqlite,@$cut);
    my ($code,undef,$err) = WorkflowCheck::command('',$cli,qw(project init),@init);
    ok($code && -e "cut/$cut->[0]","interrupted after $cut->[1]") or diag $err;
    ok(!-e 'Ledger/.git/servitor-created.json','creation has no final receipt');
}
reject(qr/conflicts/,'Ledger',@from,qw(--preset codex));
reject(qr/conflicts/,'Ledger',@from,@route,qw(--setup-timeout-seconds 150 --setup-timeout-retries 2));
my @results = concurrent(qw(project init),@init);
my $r = $results[0];
is_deeply($r->{setup_recovery},{attempt_timeout_seconds=>150,timeout_retries=>1},'recovered Setup settings');
is_deeply($r,$results[1],'one Project, draft, brief and Run');
isnt($r->{authorization_id},$saved->{authorization_id},'distinct Project Run');
is($r->{specification}{state},'draft','no automatic approval');
ok(!-e 'launched','no provider dispatched on creation');
is_deeply(one(@source,'--show')->{draft},$saved->{draft},'source preserved');
chdir 'Ledger' or die $!;
my $paths = WorkflowCheck::git(qw(ls-files --others --exclude-standard));
unlike($paths,qr{\.servitor/(?:providers/|run-defaults|resources|executors|init\.json)},'local provider and grants ignored by Git');
like($paths,qr{\.servitor/workflows/telos\.json},'editable workflows can be versioned');
my @runs = rows(qw(authorization list));
is(scalar @runs,1,'one measured Project Run across interrupted starts');
is_deeply($runs[0]{source}{grants}{subscription}{providers},['writer'],'only explicit Project provider authorized');
my @instances = rows(qw(workflow instance list));
is(scalar @instances,1,'one initial interview');
is($instances[0]{refs}{brief},"# Café\n\nPay €19.90.\n",'exact saved draft, including trailing newline');
is($instances[0]{refs}{draft_id},$r->{specification}{spec_id},'reserved specification pinned');
my $repo = "$dir/Ledger.Specification.git";
is(one(qw(telos spec tracking))->{repository},$repo,'dedicated publication repository');
is(WorkflowCheck::git("--git-dir=$repo",'for-each-ref'),'','no Git publication');
my $writer = until_event('successor_started')->{detail};
until_event('decision_requested');
my $q = one(qw(workflow decision list --id),$writer,'--open');
is($q->{request}{preview},$saved->{draft},'normal Spec review receives the saved text');
is(scalar rows(qw(telos spec list)),0,'review still unpublished');
put('answer',{expected=>$q->{visit},subject=>$q->{request}{subject},operation_id=>'accepted',choice=>'approve'});
one(qw(workflow decision respond --id),$q->{id},qw(--file answer));
until_event('effect_receipt');
my $head = WorkflowCheck::git("--git-dir=$repo",'rev-parse','main');
is(WorkflowCheck::git("--git-dir=$repo",'show','main:project.md'),encode_utf8($saved->{draft}),'approval publishes reviewed Markdown');
my $doc = decode_json(WorkflowCheck::git("--git-dir=$repo",'show','main:specification.json'));
is($doc->{project_id},$r->{project_id},'portable identity matches creation');
is($doc->{spec_id},$r->{specification}{spec_id},'published reserved draft');
put('.servitor/run-defaults.json',{version=>1,grants=>{}});
chdir $dir or die $!;
my $again = one(qw(project init),@init);
is($again->{brief_id},$r->{brief_id},'replay after approval retains original interview');
is($again->{specification}{state},'published','reports current state');
is(WorkflowCheck::git("--git-dir=$repo",'rev-parse','main'),$head,'no duplicate publication');
chdir 'Ledger' or die $!;
is_deeply(one(qw(resource defaults))->{grants},{},'replay leaves edited grants alone');
one(qw(telos spec untrack));
chdir $dir or die $!;
reject(qr/destination changed/,@init);
put('agy',"#!/bin/sh\nexit 1\n",1);
my $agy = one(qw(project init Neon),@from,qw(--preset agy --git-write));
is_deeply($agy->{initial_route},{provider=>'agy',model=>'gemini-4-neon-medium',git_write=>JSON::PP::true},'agy Project pins Neon Medium and Git grant');
# Recreate the state after the first directory was published but the
# embedded bare repository has yet to move into place.
my @base = ('Separate',@from,qw(--preset codex --setup-timeout-seconds 30));
my @separate = (@base,qw(--model sol --effort medium --git-write));
reject(qr/bundled Codex/,'Invalid',@from,@route,'--git-write');
reject(qr/only once/,@separate,'--no-git-write');
ok(!-e 'Separate' && !-e 'Separate.Specification.git' && !-e 'Invalid' && !-e 'Invalid.Specification.git',
    'route errors publish neither destination');
my $split = one(qw(project init),@separate);
my $selected = {provider=>'codex',model=>'sol',effort=>'medium',git_write=>JSON::PP::true};
is_deeply($split->{initial_route},$selected,'explicit Project settings in creation receipt');
my $profile = 'Separate/.servitor/executors.json';
my $data = {version=>1,executors=>{default=>{providers=>[$selected]}}};
is_deeply(ResourceConfig::read_object($profile),$data,'settings installed before the Project Run');
reject(qr/conflicts/,@base,qw(--model changed --effort medium --git-write));
reject(qr/conflicts/,@base,qw(--model sol --effort low --git-write));
reject(qr/conflicts/,@base,qw(--model sol --effort medium));
is_deeply($split->{setup_recovery},{attempt_timeout_seconds=>30,timeout_retries=>0},'preset accepts deadline');
rename 'Separate.Specification.git','Separate/.git/servitor-specification' or die $!;
unlink 'Separate/.git/servitor-created.json' or die $!;
mkdir 'Separate.Specification.git' or die $!;
reject(qr/already exists/,@separate);
rmdir 'Separate.Specification.git' or die $!;
{
    local $ENV{GIT_DIR} = "$dir/Ledger/.git";
    is_deeply(one(qw(project init),@separate),$split,
        'recover directory move without inheriting Git scope');
}
my $updated = {version=>1,executors=>{default=>{providers=>[{provider=>'codex',model=>'replacement'}]}}};
put($profile,$updated);
is_deeply(one(qw(project init),@separate),$split,'completed replay reports original creation route and Run');
is_deeply(ResourceConfig::read_object($profile),$updated,'replay preserves model edit and revoked Git grant');
put('resources',{version=>1,providers=>{writer=>'api'},resources=>{api=>{}},reports=>{writer=>['credits']}});
put('defaults',{version=>1,grants=>{api=>{access=>'metered',limits=>{credits=>12}}}});
my $meter = one(qw(project init Metered),@from,qw(--provider writer --executable writer --resources resources --run-defaults defaults --model custom-model --effort high));
is_deeply($meter->{initial_route},{provider=>'writer',model=>'custom-model',effort=>'high'},
    'custom provider settings compose with explicit metering');
chdir 'Metered' or die $!;
my $grants = one(qw(authorization list))->{source}{grants};
is($grants->{api}{limits}{credits},12,'explicit metered limit on first Run');
ok(!exists $grants->{subscription},'Workspace subscription never transferred');
done_testing();
