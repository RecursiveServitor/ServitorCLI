#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use ProjectInit ();
use WorkflowCheck ();

my $root = abs_path("$FindBin::Bin/..");
my $cli = "$root/bin/servitor";
my $legacy = "$root/bundles/starter-v1";
my $bundle = "$root/bundles/starter-v2";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir/bin:$ENV{PATH}";
local $ENV{MARKER} = "$dir/invoked";
my $adapter = "#!/bin/sh\ntouch \"\$MARKER\"\nexit 88\n";
sub put {
    my ($path,$bytes,$exec) = @_;
    open my $fh,'>:raw',$path or die "$path: $!";
    print {$fh} $bytes or die $!;
    close $fh or die $!;
    chmod 0700,$path or die $! if $exec;
}
sub read_file {
    open my $fh,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return <$fh>;
}
sub fresh {
    my $project = "$dir/$_[0]";
    make_path($project);
    chdir $project or die $!;
    return $project;
}
sub run_cli {
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,@_);
    die "@_: $err" if $status;
    return decode_json($out);
}
sub reject {
    my ($pattern,@args) = @_;
    my ($status,undef,$err) = WorkflowCheck::command('', $cli,@args);
    ok($status && $err =~ $pattern,"@args rejected with diagnostic") or diag $err;
}

make_path("$dir/bin");
put("$dir/bin/codex",$adapter,1);
my $blank = fresh('blank');
my $created = run_cli('init');
is($created->{project},$blank,'initialize current plain directory');
is($created->{installed}[-1],'workflows.json','registry included');
ok(!-e '.git' && !-e "$dir/state",'no Git or persistent controller state');
is($created->{bundle},'starter-v2','new starter');
is(read_file('.servitor/skills/fold.md'),read_file("$root/workflows/skills/fold.md"),'install the optional Fold skill');
is($created->{preset},'codex','default subscription preset');
is_deeply(run_cli(qw(resource defaults))->{grants}{subscription}{providers},['codex'],'subscription limited to default route');
my $catalog = run_cli(qw(workflow catalog));
is_deeply([sort keys %{$catalog->{workflows}}],[qw(explore improvement setup spec telos work)],'six active selections');
is_deeply([sort keys %{$catalog->{examples}}],[qw(document-delivery draft-review software-delivery)],'optional examples');
is_deeply([sort keys %{$catalog->{installation}}],[qw(implementation improvement supplement)],'limited installer');
for my $slot (qw(telos spec setup improvement work explore)) {
    is(read_file(".servitor/workflows/$slot.json"),read_file("$root/workflows/$slot.json"),"$slot copied");
    ok(run_cli('workflow','check',$slot)->{ok},"$slot validates");
}
is_deeply(run_cli('init')->{installed},[],'plain reinitialization is a no-op');
is(run_cli(qw(project composer))->{default}{selection},'telos','editable starter available in composer');
my $workflow='.servitor/workflows/telos.json';
my $artifact = decode_json(read_file($workflow));
my $fold = $artifact->{policy}{role_bindings}{skills}[0];
my $original = $fold->{files};
$fold->{files} = ['.servitor/skills/spec-writer.md'];
put($workflow,encode_json($artifact));
my $conflict = qr/Conflicting instruction name 'spec-writer'.*roles\/spec-writer\.md.*skills\/spec-writer\.md/;
for my $slot (qw(telos spec)) {
    my ($status,$out) = WorkflowCheck::command('', $cli,'workflow','check',$slot);
    is($status >> 8,1,"$slot rejects a name shared across workflow policies");
    like(decode_json($out)->{error},$conflict,'diagnostic identifies both conflicting paths');
}
reject($conflict,'init');
$fold->{files} = $original;
$artifact->{triggers}[0]{label}='Edited trigger';
put($workflow,encode_json($artifact));
my $before = read_file($workflow);
is_deeply(run_cli('init')->{installed},[],'leave edited artifact in place');
is(read_file($workflow),$before,'preserve bytes');
is(run_cli(qw(project composer))->{triggers}[0]{label},'Edited trigger','accepted edit still active');

my $role = '.servitor/roles/workflow-designer.md';
put($role,"Editorial instructions.\n");
run_cli('init');
is(read_file($role),"Editorial instructions.\n",'edited role retained');
unlink $role or die $!;
reject(qr/Missing role file.*workflow-designer/,'init');
ok(!-e $role,'no silent restoration of an absent role');

fresh('route');
reject(qr/only once/,qw(init --model one --model two));
reject(qr/only once/,qw(init --effort medium --effort high));
reject(qr/only once/,qw(init --git-write --no-git-write));
reject(qr/only once/,qw(init --git-write --git-write));
reject(qr/Invalid --model/,qw(init --model),' ');
reject(qr/Invalid --effort/,qw(init --effort),"medium\n");
reject(qr/Invalid --model/,qw(init --model --git-write));
reject(qr/bundled Codex/,qw(init --provider other --git-write));
reject(qr/bundled Codex/,qw(init --provider codex --executable),"$dir/bin/codex",'--git-write');
ok(!-e '.servitor','invalid route settings leave no installation');
my @route = (qw(init --model),"s\xc3\xb8l",qw(--effort medium --git-write));
my $explicit = run_cli(@route);
my $config = '.servitor/executors.json';
my $expected_route = {provider=>'codex',model=>"s\x{f8}l",effort=>'medium',git_write=>JSON::PP::true};
is_deeply($explicit->{initial_route},$expected_route,'initial route is typed and UTF-8 decoded');
is_deeply(decode_json(read_file($config))->{executors}{default}{providers},[$expected_route],
    'only one route with the selected settings');
is_deeply(run_cli(@route)->{installed},[],'same explicit options replay');
my $resolved = run_cli(qw(executor resolve default))->{selected};
ok(!exists $resolved->{git_write} && $resolved->{model} eq $expected_route->{model}
    && $resolved->{effort} eq 'medium','ordinary selection uses settings without write authority');
for my $slot (qw(telos spec setup improvement)) {
    my $report = run_cli(qw(workflow check),$slot);
    my @routes = map { @{$_->{routes}//[]} } @{$report->{stages}};
    ok(@routes && !(grep { exists $_->{git_write} } @routes),"$slot gets no Git grant");
}
reject(qr/Conflicting git_write/,qw(init --no-git-write));
reject(qr/Conflicting model/,qw(init --model other));
reject(qr/Conflicting effort/,qw(init --effort low));
my $edited = decode_json(read_file($config));
delete $edited->{executors}{default}{providers}[0]{git_write};
my $bytes = encode_json($edited);
put($config,$bytes);
run_cli('init');
run_cli(qw(init --no-git-write));
reject(qr/Conflicting git_write/,@route);
is(read_file($config),$bytes,'replay never reinstates a revoked grant');
fresh('opt-out');
my $off = run_cli(qw(init --provider codex --model local --no-git-write));
is_deeply($off->{initial_route},{provider=>'codex',model=>'local',git_write=>JSON::PP::false},
    'explicit opt-out with no effort specified');
ok(!-e '.servitor/run-defaults.json','provider settings grant no subscription');
ok(!-e "$dir/invoked",'initialization and read-only route checks do not invoke Codex');

fresh('timed');
reject(qr/--setup-timeout-seconds/,qw(init --setup-timeout-retries 1));
for my $bad (qw(0 -1 1.5 1000000000 1e2)) {
    reject(qr/--setup-timeout-seconds/,'init','--setup-timeout-seconds',$bad);
}
reject(qr/--setup-timeout-retries/,qw(init --setup-timeout-seconds 10 --setup-timeout-retries -1));
reject(qr/--setup-timeout-retries/,qw(init --setup-timeout-seconds 10 --setup-timeout-retries 1000000000));
ok(!-e '.servitor','invalid options publish no files');
my @timed = qw(init --setup-timeout-seconds 150 --setup-timeout-retries 1);
my $deadline = {attempt_timeout_seconds=>150,timeout_retries=>1};
is_deeply(run_cli(@timed)->{setup_recovery},$deadline,'reports effective settings');
my $setup = '.servitor/workflows/setup.json';
my $expected = decode_json(read_file("$root/workflows/setup.json"));
$expected->{policy}{states}{design}{recovery} = {%$deadline,read_only=>JSON::PP::true};
is_deeply(decode_json(read_file($setup)),$expected,'only Setup design recovery changed');
is(read_file('.servitor/workflows/telos.json'),read_file("$root/workflows/telos.json"),'Telos remains untimed');
is_deeply(run_cli(@timed)->{installed},[],'same flags replay');
is_deeply(run_cli('init')->{setup_recovery},$deadline,'plain replay preserves the selected deadline');
$expected->{policy}{states}{design}{recovery}{timeout_retries} = 0;
put($setup,encode_json($expected));
reject(qr/Conflicting Setup recovery/,@timed);
is_deeply(run_cli('init')->{setup_recovery},{%$deadline,timeout_retries=>0},'edited allowance preserved');
fresh('deadline-only');
is_deeply(run_cli(qw(init --setup-timeout-seconds 8))->{setup_recovery},
    {attempt_timeout_seconds=>8,timeout_retries=>0},'deadline grants no retries by default');
fresh('legacy');
reject(qr/does not supply/, 'init','--bundle',$legacy,qw(--setup-timeout-seconds 10));
is(run_cli('init','--bundle',$legacy)->{bundle},'starter-v1','old bundle still available');
ok(!-e '.servitor/run-defaults.json','legacy installation adds no grants');
is_deeply(run_cli('init')->{installed},[],'plain reinitialization honors old receipt');
is(run_cli(qw(project composer))->{default}{selection},'interview','no unrequested workflow upgrade');
ok(!-e '.servitor/workflows/setup.json','no automatic Setup in legacy projects');
reject(qr/Conflicting installation/, 'init','--bundle',$bundle);

my $checkout = fresh('checkout with spaces');
system(qw(git init -q)) == 0 or die $!;
make_path('src','.servitor/providers');
put('notes','untouched');
put('.servitor/providers/custom',$adapter,1);
chdir 'src' or die $!;
is(run_cli(qw(init --provider custom))->{project},$checkout,'use Git root from subdirectory');
is_deeply(run_cli('init')->{installed},[],'replay remembers custom provider');
is(run_cli(qw(executor resolve default))->{selected}{provider},'custom','project executable selected');
ok(!-e '.servitor' && read_file('../notes') eq 'untouched','unrelated paths untouched');
reject(qr/selection conflicts.*init\.json/,qw(init --provider other));
ok(!-e '../.servitor/run-defaults.json','custom route has no implicit grant');
reject(qr/Subscription selection conflicts/,qw(init --provider custom --subscription));

fresh('preset');
run_cli(qw(init --preset codex));
my $grant=run_cli(qw(resource defaults))->{grants}{subscription};
is($grant->{access},'subscription','explicit preset uses available subscription quota');
is_deeply($grant->{providers},['codex'],'only selected provider authorized');
is_deeply(run_cli(qw(init --preset codex))->{installed},[],'repeat preset');
put('.servitor/run-defaults.json','{"version":1,"grants":{}}');
run_cli('init');
is_deeply(run_cli(qw(resource defaults))->{grants},{},'operator removal of grant survives rerun');

unlink '.servitor/run-defaults.json' or die $!;
like(run_cli('init')->{warnings}[0],qr/run-defaults\.json/,'report a removed grant file');
ok(!-e '.servitor/run-defaults.json','never restore deliberately removed authority');
fresh('shadowed');
make_path('.servitor/providers');
put('.servitor/providers/codex',$adapter,1);
reject(qr/shadowed.*providers\/codex/,qw(init --preset codex));
ok(!-e '.servitor/run-defaults.json','preset cannot grant access to a shadowing project executable');

fresh('custom installer');
put('source provider',$adapter,1);
run_cli(qw(init --provider writer --subscription --executable),'source provider');
is_deeply(run_cli(qw(resource defaults))->{grants}{subscription}{providers},['writer'],'custom subscription targets selected provider');
ok(-x '.servitor/providers/writer','installed executable');
unlink 'source provider' or die $!;
is_deeply(run_cli('init')->{installed},[],'replay independent of external source');
is(read_file('.servitor/providers/writer'),$adapter,'standalone provider bytes intact');

fresh('reject');
reject(qr/Unknown preset/,qw(init --preset absent));
reject(qr/Usage:/,qw(init --subscription));
reject(qr/expected an executable/i,qw(init --provider tool --executable missing));
reject(qr/absent.*unavailable/,qw(init --provider absent));
reject(qr/provider name/,qw(init --provider ../escape));
reject(qr/Usage:/,qw(init --provider tool --preset codex));
{
    local $ENV{PATH}='/usr/bin:/bin';
    my $new=decode_json(read_file("$bundle/manifest.json"));
    make_path('assets/files');
    put('assets/files/workflows.json',read_file("$bundle/files/workflows.json"));
    $new->{presets}{codex}{requires}=['missing-program-123'];
    put('assets/manifest.json',encode_json($new));
    reject(qr/missing-program-123.*PATH.*--provider/,qw(init --bundle assets));
    $new->{assets}{'workflows.json'}='spec.json';
    put('assets/manifest.json',encode_json($new));
    reject(qr/Duplicate or reserved bundle file/,qw(init --bundle assets));
    delete $new->{assets}{'workflows.json'};
    $new->{assets}{'../escape'}='spec.json';
    put('assets/manifest.json',encode_json($new));
    reject(qr/Invalid bundle path/,qw(init --bundle assets));
    delete $new->{assets}{'../escape'};
    $new->{assets}{'roles/missing.md'}='../escape';
    put('assets/manifest.json',encode_json($new));
    reject(qr/Invalid bundle path/,qw(init --bundle assets));
    my $meta=decode_json(read_file("$legacy/manifest.json"));
    $meta->{presets}{codex}{requires}=['missing-program-123'];
    make_path('alternate/files/workflows');
    put('alternate/manifest.json',encode_json($meta));
    put("alternate/files/$_",read_file("$legacy/files/$_")) for @{$meta->{files}};
    reject(qr/missing-program-123.*PATH/,qw(init --bundle alternate --preset codex));
    my $stage=decode_json(read_file('alternate/files/workflows/interview.json'));
    $stage->{policy}{states}{assessing}{outcomes}{ask}='invalid';
    put('alternate/files/workflows/interview.json',encode_json($stage));
    reject(qr/unknown transition/,qw(init --bundle alternate));
    push @{$meta->{files}},'../escape';
    put('alternate/manifest.json',encode_json($meta));
    reject(qr/Invalid bundle path/,qw(init --bundle alternate));
    $meta->{version}=2;
    put('alternate/manifest.json',encode_json($meta));
    reject(qr/version 1/,qw(init --bundle alternate));
}
ok(!-e '.servitor','failed checks publish nothing');
{
    make_path('minimal');
    for my $command (qw(realpath perl)) {
        symlink WorkflowCheck::executable($command),"minimal/$command" or die $!;
    }
    local $ENV{PATH}="$dir/reject/minimal";
    reject(qr/sqlite3.*PATH/,'init');
    reject(qr/sqlite3.*PATH/,'start');
}
my ($init_status,$init_help)=WorkflowCheck::command('',$cli,'init','--help');
ok(!$init_status && $init_help =~ /Telos, Spec, Setup and Improvement/ && $init_help =~ /--subscription/,
    'init help identifies installed workflows and subscription option');
my ($help_status,$help)=WorkflowCheck::command('',$cli,'start','--help');
ok(!$help_status && $help =~ /servitor start.*--interval/,'help describes foreground controller');

# Names and decisions in another bundle belong entirely to its artifacts.
fresh('renamed');
make_path('kit/files','kit/files/documents','.servitor/providers');
put('.servitor/providers/writer',$adapter,1);
put('kit/manifest.json',encode_json({
    version=>1,id=>'editorial-v1',profile=>'scribe',provider=>'writer',presets=>{},
    files=>['workflows.json','documents/outline.json'],
}));
put('kit/files/workflows.json',encode_json({
    version=>1,workflows=>{outline=>'.servitor/documents/outline.json'},entry_points=>{brief=>'outline'},
}));
put('kit/files/documents/outline.json',encode_json({
    version=>1,id=>'book-outline',triggers=>[{id=>'compose',event=>'composer.submitted',version=>1,
        label=>'Outline',prompt=>'Describe the book',inputs=>{brief=>'text'}}],
    definition=>{initial=>'draft',states=>[qw(draft done)],terminal=>['done'],transitions=>[
        {name=>'finish',from=>'draft',to=>'done',requires=>[]}]},
    policy=>{states=>{draft=>{executor_profile=>'scribe',outcomes=>{ok=>'finish'}}}},
}));
is(run_cli(qw(init --bundle kit))->{bundle},'editorial-v1','another bundle is installable');
is_deeply(run_cli(qw(project composer))->{default},{selection=>'outline',trigger=>'compose'},
    'installed trigger is data');
is(run_cli(qw(executor resolve scribe))->{selected}{provider},'writer','bundle selects a different profile');
reject(qr/Conflicting installation.*init\.json/,'init');
is_deeply(run_cli(qw(init --bundle kit))->{installed},[],'alternate bundle replays');

fresh('conflicts');
make_path('.servitor');
put('.servitor/workflows.json','local registry');
reject(qr/Conflict.*workflows\.json/,qw(init --preset codex));
is(read_file('.servitor/workflows.json'),'local registry','existing registry preserved');
ok(!-e '.servitor/executors.json' && !-e '.servitor/run-defaults.json','late path conflict installs nothing');
fresh('links');
make_path('.servitor','outside');
symlink '../outside','.servitor/workflows' or die $!;
reject(qr/directory.*workflows/,qw(init));
ok(!-e 'outside/telos.json','never follow a destination directory symlink');

# Interrupt actual publication in a project that already has configuration.
# Exercise both sides of recording install metadata, without production hooks.
for my $cut (qw(executors.json workflows/setup.json init.json)) {
    my $timed = $cut eq 'workflows/setup.json';
    (my $label = $cut) =~ s{/}{-};
    fresh("interrupted-$label");
    make_path('.servitor');
    my $publish=\&ProjectInit::publish;
    {
        no warnings 'redefine';
        local *ProjectInit::publish=sub {
            my ($dest,$stage,$names)=@_;
            my @partial;
            for (@$names) { push @partial,$_; last if $_ eq $cut }
            $publish->($dest,$stage,\@partial);
            die "interrupted\n";
        };
        eval { ProjectInit::install($root,$bundle,$timed ? {'setup-timeout-seconds'=>150,'setup-timeout-retries'=>1} : {}) };
        is($@,"interrupted\n","cut after $cut");
    }
    ok(-f ".servitor/$cut" && !-e '.servitor/workflows.json','no partial workflow selection');
    my $inode=(stat '.servitor/executors.json')[1];
    my $replay = $timed ? run_cli(@timed) : run_cli('init');
    is($replay->{installed}[-1],'workflows.json','replay completes installation');
    is_deeply($replay->{setup_recovery},$deadline,'restore deadline after interrupted copy') if $timed;
    is((stat '.servitor/executors.json')[1],$inode,'never replace an already published file');
    is_deeply(run_cli('init')->{installed},[],'lost final acknowledgement replays');
}
ok(!-e $ENV{MARKER},'initialization never invoked a provider');
for my $args (
    [qw(--verification-timeout-retries 0)],
    [qw(--verification-timeout-seconds 0)],
    [qw(--verification-timeout-seconds -1)],
    [qw(--verification-timeout-seconds 1000000000)],
    [qw(--verification-timeout-seconds 1.5)],
    [qw(--verification-timeout-seconds 1 --verification-timeout-retries -1)],
    [qw(--verification-timeout-seconds 1 --verification-timeout-retries 1000000000)],
) {
    fresh('invalid-verification');
    reject(qr/verification-timeout/, 'init',@$args);
    ok(!-e '.servitor','invalid verification publishes nothing');
}
for my $retries (undef,0,999999999) {
    fresh('verification-'.($retries//'omitted'));
    my @args = ('--verification-timeout-seconds','999999999',
        (defined $retries ? ('--verification-timeout-retries',$retries) : ()));
    my $expected = {attempt_timeout_seconds=>999999999,
        (defined $retries ? (timeout_retries=>$retries) : ())};
    my $installed = run_cli('init',@args,qw(--setup-timeout-seconds 150 --setup-timeout-retries 1));
    is_deeply($installed->{verification},$expected,'effective verification policy');
    is_deeply($installed->{setup_recovery},{attempt_timeout_seconds=>150,timeout_retries=>1},'independent Setup');
    is_deeply(decode_json(read_file('.servitor/workflows.json'))->{verification},$expected,'persisted policy');
    is_deeply(run_cli('init')->{verification},$expected,'omission preserves policy');
    is_deeply(run_cli('init',@args)->{installed},[],'matching initialization replay');
    reject(qr/Conflicting verification/,qw(init --verification-timeout-seconds 1));
}
fresh('interrupted-verification');
make_path('.servitor');
{
    my $publish = \&ProjectInit::publish;
    no warnings 'redefine';
    local *ProjectInit::publish = sub {
        my ($dest,$stage,$names) = @_;
        $publish->($dest,$stage,[grep { $_ ne 'workflows.json' } @$names]);
        die "interrupted\n";
    };
    eval { ProjectInit::install($root,$bundle,{'verification-timeout-seconds'=>120,'verification-timeout-retries'=>0}) };
    is($@,"interrupted\n",'verification installation interrupted before registry publication');
}
ok(-f '.servitor/init.json' && !-e '.servitor/workflows.json','only registry pending');
reject(qr/Conflicting verification/,qw(init --verification-timeout-seconds 120));
ok(!-e '.servitor/workflows.json','conflicting replay publishes nothing');
is_deeply(run_cli('init')->{verification},{attempt_timeout_seconds=>120,timeout_retries=>0},
    'omitted flags recover recorded policy after interrupted publication');
done_testing;
