#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowCheck ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
my $root = "$dir/config/servitor/workspaces";
sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} encode_utf8($body);
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub run {
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,'workspace',@_);
    die "@_: $err" if $status;
    return decode_json($out);
}
sub rejected {
    my ($label,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,'workspace',@args);
    ok($status && length $err,$label) or diag $out;
}
sub calls {
    open my $fh,'<',"$dir/calls" or die $!;
    return [map {decode_json($_)} <$fh>];
}
make_path("$dir/empty","$dir/repo/.servitor/providers");
chdir "$dir/repo" or die $!;
system('git','init','-q') == 0 or die;
put('.servitor/providers/mock',qq{#!/bin/sh\ntouch "$dir/shadow"\nexit 1\n},1);
chdir $dir or die $!;
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('atq',"#!/bin/sh\nexit 0\n",1);
put('codex',qq{#!/bin/sh\ntouch "$dir/codex-called"\nexit 1\n},1);
put('mock',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(getcwd);
use JSON::PP;
my $req = do {open my $fh,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die $!;local $/;decode_json(<$fh>)};
my $prompt = do {local $/;<STDIN>};
open my $log,'>>',"$ENV{FIXTURE}/calls" or die $!;
print {$log} encode_json({cwd=>getcwd(),read_only=>$ENV{SERVITOR_READ_ONLY},
    role=>($prompt =~ /Workspace Telos/ ? 1 : 0),
    status_guidance=>($prompt =~ /Keep live delivery status out of change briefs/ ? 1 : 0),history=>$req->{history},initial=>$req->{initial_refs}}),"\n";
close $log or die $!;
exit 5 if $req->{initial_refs}{brief} eq 'Retry' && !-e "$ENV{FIXTURE}/repaired";
my $history = $req->{history};
my $result = !@$history ? {outcome=>'ask',refs=>{question=>'Which amount?'}}
    : {outcome=>'draft',refs=>{draft=>'# Receipt: '.($history->[-1]{refs}{changes}//$history->[-1]{refs}{answer})}};
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
chdir "$dir/empty" or die $!;
rejected('no implicit initialization','show');
rejected('reject traversal',qw(init --name ../escape));
my $default = run('init');
is($default->{workspace},'default','default Workspace');
is($default->{profile},'telos','separate profile');
is($default->{selected}{provider},'codex','Codex preset');
is($default->{grants}{subscription}{origin},'workspace','subscription belongs to the Workspace');
ok(!-e "$dir/codex-called",'initialization does not call Codex');
my @provider = qw(--provider mock --executable ../mock);
run('init',qw(--name limited),@provider);
rejected('no implicit custom provider spending',qw(telos --name limited idea));
my @name = qw(--name personal);
my @telos = ('telos',@name,qw(--id receipt));
my $ws = run('init',@name,@provider,qw(--subscription --model sol --effort medium));
is($ws->{directory},"$root/personal",'named Workspace outside caller');
is($ws->{selected}{model},'sol','model configured');
is(run('init',@name)->{selected}{effort},'medium','re-initialization preserves settings');
rejected('conflicting route rejected','init',@name,qw(--model other));
rejected('empty message rejected',@telos,' ');
ok(!-e "$dir/calls",'no inference during setup or invalid input');
my $idea = 'Kvittering til caféen';
# Interrupt the actual controller between the committed transition and
# decision creation. No synthetic change to workflow or action history.
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
mkdir "$dir/cut" or die $!;
put("$dir/cut/sqlite3",<<'CUT',1);
#!/bin/bash
set -eu
if [[ "$*" == *workflow.sqlite3* && "$*" != *-readonly* ]]; then
    input=$(mktemp)
    trap 'rm -f "$input"' EXIT
    cat > "$input"
    if grep -Fq 'INSERT INTO operator_decisions(' "$input" && mkdir "$CUT_ONCE" 2>/dev/null; then
        echo 'interrupted decision insert' >&2
        exit 1
    fi
    "$SQLITE" "$@" < "$input"
else
    exec "$SQLITE" "$@"
fi
CUT
sub interrupt {
    my ($kind,$sequence,@args) = @_;
    my ($status,$out,$err);
    {
        local $ENV{SQLITE} = $sqlite;
        local $ENV{CUT_ONCE} = "$dir/cut/$kind";
        local $ENV{PATH} = "$dir/cut:$ENV{PATH}";
        ($status,$out,$err) = WorkflowCheck::command('',$cli,'workspace',@telos,@args);
    }
    my $command = 'servitor workspace telos --name personal --id receipt';
    ok($status && !$out && -d "$dir/cut/$kind" && $err =~ /\Q$command\E/,
        "interrupted $kind reports the resume command") or diag $err,$out;
    my $view = run(@telos,'--show');
    my $pending = $view->{pending_decision};
    ok(!exists $view->{$kind},'no premature reply offered');
    is($pending->{sequence},$sequence,'current recorded turn');
    is($pending->{kind},$kind,'kind of missing decision');
    is($pending->{resume},$command,'specific Workspace and conversation');
    my $list = run('telos',@name,'--list');
    is_deeply($list->[0]{pending_decision},{kind=>$kind,sequence=>$sequence,resume=>$command},
        'listing identifies pending turn without copying its contents');
    my @reply = $kind eq 'question' ? ('Premature') : ('--save');
    ($status,$out,$err) = WorkflowCheck::command('',$cli,'workspace',@telos,'--expected',$sequence,@reply);
    ok($status && $err =~ /\Q$command\E/,"premature $kind response suggests resume") or diag $err;
    is_deeply(run(@telos,'--show'),$view,'inspection and premature reply leave the visit intact');
    my $calls = scalar @{calls()};
    my $ready = run(@telos);
    is($ready->{$kind},$pending->{text},"resume presents exact $kind");
    is($ready->{authorization_id},$view->{authorization_id},'same Run');
    is($ready->{sequence},$sequence,'same visit');
    ok(!exists $ready->{pending_decision},'decision is now open');
    is_deeply(run(@telos),$ready,'repeated resume is idempotent');
    is(scalar @{calls()},$calls,'no new provider call');
    return $ready;
}
my $q = interrupt('question',1,encode_utf8($idea));
is($q->{question},'Which amount?','first turn from empty directory');
is($q->{sequence},1,'question sequence');
ok($q->{authorization_id},'interview has a Run');
is_deeply([glob("$dir/empty/{*,.[!.]*}")],[],'caller remains empty');
is_deeply(run(qw(telos --list)),[],'default has independent history');
my $first = calls()->[0];
ok($first->{read_only} && $first->{role},'read-only launch with Workspace role');
ok($first->{status_guidance},'Workspace brief guidance reaches the provider');
is($first->{initial}{brief},$idea,'Unicode idea reached the executor');
is($first->{cwd},$ws->{directory},'provider runs in the Workspace');
chdir "$dir/repo" or die $!;
is(run(@telos,'--show')->{question},$q->{question},'resume from a Git checkout');
is(run('telos',@name,'--list')->[0]{brief},$idea,'listing retains original idea');
put('answer','Afregnet €19.90');
my $draft = interrupt('draft',3,qw(--expected 1 --file answer));
is($draft->{draft},'# Receipt: Afregnet €19.90','relative file, Unicode answer and history');
is_deeply(run(@telos,qw(--expected 1 --file answer)),$draft,'reply replay returns same draft');
rejected('conflicting reply rejected',@telos,qw(--expected 1 different));
my $rev = run(@telos,'--expected',3,'Settled amount only');
is($rev->{draft},'# Receipt: Settled amount only','revision replaces draft');
my $saved = run(@telos,qw(--expected 5 --save));
is($saved->{state},'saved','explicit save completes the interview');
is($saved->{authorization_id},$q->{authorization_id},'same Run throughout');
is($saved->{draft},$rev->{draft},'saved exact revision');
rejected('an unbound brief cannot supply a Project', 'telos',@name,qw(--id revisit --from receipt));
is_deeply(run(@telos,qw(--expected 5 --save)),$saved,'save replay');
my $view = run(@telos,'--show');
is_deeply([map {$_->{name}} @{$view->{history}}],[qw(ask answer draft revise draft save)],'ordered durable history');
is(scalar @{calls()},3,'inspection, conflicts, save and replay never dispatch');
ok(!-e "$dir/shadow" && !-e '.servitor/init.json','ignores caller provider and leaves Project uninitialized');
ok(!-e "$root/personal/.git",'no repository created');
run('init',qw(--name other --provider mock --executable ../mock --subscription));
my @other = qw(telos --name other --id receipt);
my $failed = run(@other,'Retry');
is($failed->{action_state},'failed','failure is recoverable');
ok($failed->{retry},'failed launch exposed');
rejected('stale retry rejected',@other,qw(--retry stale));
put("$dir/repaired",'ok');
my $fresh = run(@other,'--retry',$failed->{retry});
is($fresh->{question},$q->{question},'explicit retry succeeds');
is($fresh->{authorization_id},$failed->{authorization_id},'retry keeps original Run');
isnt($fresh->{authorization_id},$saved->{authorization_id},'same conversation ID isolated across Workspaces');
is(run(@telos,'--show')->{state},'saved','first Workspace still saved');
chdir "$root/personal" or die $!;
for my $kind (qw(spec work)) {
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,'telos',$kind,'list');
    ok(!$status && !length $out,"no $kind created") or diag $err;
}
done_testing();
