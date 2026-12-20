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
use Time::HiRes qw(sleep);
use WorkflowCheck ();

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
sub put {
    my ($path,$body,$exec) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref $body ? encode_json($body) : encode_utf8($body);
    close $fh or die $!;
    chmod 0700,$path or die $! if $exec;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map {decode_json($_)} split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub reject {
    my ($why,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(project init),@args);
    ok($status && !length $out && $err =~ $why,"@args rejected") or diag $out,$err;
}
sub until_event {
    my ($event) = @_;
    for (1..55) {
        my $step = one('step');
        my $got = $step->{event} // '';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery/;
        sleep .03 if $step->{status};
    }
    die "Never reached $event\n";
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('atq',"#!/bin/sh\nexit 0\n",1);
put('codex',"#!/bin/sh\nexit 77\n",1);
put('interviewer',<<'SCRIPT',1);
#!/usr/bin/env perl
use JSON::PP;
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die;
print {$out} encode_json({outcome=>'draft',refs=>{draft=>"# Caf\x{e9}\n\nPay \x{20ac}19.90.\n"}});
SCRIPT
put('writer',<<'SCRIPT',1);
#!/usr/bin/env perl
use JSON::PP;
open my $in,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die;
my $req = do { local $/; decode_json(<$in>) };
open my $log,'>>',"$ENV{FIXTURE}/launched" or die;
print {$log} "$req->{visit}\n";
my $answer = $req->{visit} eq 'draft'
    ? {outcome=>'propose',refs=>{draft=>$req->{initial_refs}{intent}}}
    : {outcome=>'ready',refs=>{intent=>$req->{initial_refs}{brief},basis=>'Saved brief',deliverables=>'Receipt',
        authority=>'{"version":1,"decisions":[],"technical":[]}',contracts=>'{"version":1,"entities":[],"retired":[]}'}};
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die;
print {$out} encode_json($answer);
SCRIPT
one(qw(workspace init --name lab --provider interviewer --executable interviewer --subscription));
my @source = qw(workspace telos --name lab --id payouts);
my $draft = one(@source,'Help with receipts');
my @from = qw(--workspace lab --from payouts);
my @route = qw(--provider writer --executable writer --subscription);
my @init = ('Ledger',@from,@route);
reject(qr/Save the Workspace brief/,@init);
ok(!-e 'Ledger' && !-e 'Ledger.Specification.git','no output for unsaved draft');
my $saved = one(@source,'--expected',$draft->{sequence},'--save');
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
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
mkdir 'cut' or die $!;
put('cut/sqlite3',<<'SCRIPT',1);
#!/bin/bash
set -eu
if [[ $PWD == "$FIXTURE/Ledger" && "$*" == *"$DB_SUFFIX"* ]]; then
    input=$(mktemp)
    trap 'rm -f "$input"' EXIT
    cat > "$input"
    "$SQLITE" "$@" < "$input"
    if grep -Fq "$MATCH" "$input"; then
        touch "$FIXTURE/cut/$DB_SUFFIX"
        kill -KILL "$PPID"
    fi
    exit 0
fi
exec "$SQLITE" "$@"
SCRIPT
for my $cut (['telos.sqlite3','INSERT INTO specification_targets'],['workflow.sqlite3','CREATE TEMP TABLE new_instance']) {
    local @ENV{qw(PATH SQLITE DB_SUFFIX MATCH)} = ("$dir/cut:$ENV{PATH}",$sqlite,@$cut);
    my ($code,undef,$err) = WorkflowCheck::command('',$cli,qw(project init),@init);
    ok($code && -e "cut/$cut->[0]","interrupted after $cut->[1]") or diag $err;
    ok(!-e 'Ledger/.git/servitor-created.json','creation has no final receipt');
}
reject(qr/conflicts/,'Ledger',@from,qw(--preset codex));
my @children;
for my $n (1,2) {
    my $pid = fork() // die $!;
    if (!$pid) {
        open STDOUT,'>',"result$n" or die $!;
        exec $cli,qw(project init),@init or die $!;
    }
    push @children,$pid;
}
my @results;
for my $n (1,2) {
    waitpid($children[$n-1],0);
    is($?,0,'concurrent replay succeeded');
    open my $fh,'<',"result$n" or die $!;
    push @results,decode_json(<$fh>);
}
my $r = $results[0];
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
# Recreate the state after the first directory was published but the
# embedded bare repository has yet to move into place.
my $split = one(qw(project init Separate),@from,qw(--preset codex));
rename 'Separate.Specification.git','Separate/.git/servitor-specification' or die $!;
unlink 'Separate/.git/servitor-created.json' or die $!;
mkdir 'Separate.Specification.git' or die $!;
reject(qr/already exists/,'Separate',@from,qw(--preset codex));
rmdir 'Separate.Specification.git' or die $!;
{
    local $ENV{GIT_DIR} = "$dir/Ledger/.git";
    is_deeply(one(qw(project init Separate),@from,qw(--preset codex)),$split,
        'recover directory move without inheriting Git scope');
}
put('resources',{version=>1,providers=>{writer=>'api'},resources=>{api=>{}},reports=>{writer=>['credits']}});
put('defaults',{version=>1,grants=>{api=>{access=>'metered',limits=>{credits=>12}}}});
my $meter = one(qw(project init Metered),@from,qw(--provider writer --executable writer --resources resources --run-defaults defaults));
chdir 'Metered' or die $!;
my $grants = one(qw(authorization list))->{source}{grants};
is($grants->{api}{limits}{credits},12,'explicit metered limit on first Run');
ok(!exists $grants->{subscription},'Workspace subscription never transferred');
done_testing();
