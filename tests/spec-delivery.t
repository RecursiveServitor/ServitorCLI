#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $root = "$FindBin::Bin/..";
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";

sub put {
    my ($path,$data,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($data) ? encode_json($data) : $data;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return @out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($wanted) = @_;
    for (1..180) {
        my $step = one('step');
        my $event = $step->{event}//$step->{status};
        return $step if $event eq $wanted;
        die encode_json($step) if $event =~ /failed|blocked|^idle$|recovery|rejected/;
        sleep .02 if $step->{status};
    }
    die "Never reached $wanted\n";
}
put("$dir/at","#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);

sub setup {
    my ($kind) = @_;
    make_path("$dir/$kind/.servitor/roles","$dir/$kind/.servitor/providers");
    chdir "$dir/$kind" or die $!;
    if ($kind eq 'software') {
        system(qw(git init -q)) == 0 or die;
        system(qw(git config user.name test)) == 0 or die;
        system(qw(git config user.email test@example.org)) == 0 or die;
        system(qw(git commit -qm base --allow-empty)) == 0 or die;
    }
    for my $role (qw(telos-interpreter-v2 spec-writer-v1 workflow-designer-v1)) {
        (my $name = $role) =~ s/-v[0-9]+$//;
        copy("$root/workflows/$role.md",".servitor/roles/$name.md") or die $!;
    }
    put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'telos'},
        workflows=>{telos=>'builtin:telos',spec=>'builtin:spec',designer=>'builtin:setup'},
        installation=>{map { $_=>{executor_profiles=>['default']} } qw(implementation supplement improvement)}});
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},resources=>{plan=>{}}});
    put('.servitor/run-defaults.json',{version=>1,grants=>{plan=>{access=>'subscription'}}});
    put('.servitor/providers/scripted',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use File::Temp;
my $cli = $ENV{SERVITOR_CLI};
sub read_cmd {
    open my $fh,'-|',@_ or die $!;
    local $/;
    my $value = <$fh>;
    close $fh or die "failed @_";
    return $value;
}
sub result {
    my ($outcome,%refs) = @_;
    open my $fh,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$fh} encode_json({outcome=>$outcome,refs=>\%refs});
    close $fh or die $!;
    exit;
}
my $r = decode_json(read_cmd($cli,qw(executor context)));
my $visit = $r->{visit};
my $brief = $ENV{BRIEF};
my $kind = $ENV{KIND};
if ($r->{definition} =~ /^telos-/) {
    result('ready',intent=>$brief,basis=>'Operator request',deliverables=>$brief);
}
result('propose',draft=>$brief) if $visit eq 'draft';
if ($visit eq 'design') {
    my $catalog = $r->{workflow_catalog};
    if (!$catalog->{workflows}{implementation}) {
        my $artifact = $catalog->{examples}{"$kind-delivery"}{artifact};
        $artifact->{id} = 'custom';
        result('change',proposal=>JSON::PP->new->encode({selection=>'implementation',
            expected=>undef,artifact=>$artifact}));
    }
    result('ready',plan=>'{"selections":["implementation"],"rationale":"Covers the brief"}');
}
die unless $r->{initial_refs}{spec_body} eq $brief;
if ($visit eq 'write') {
    result('submitted',candidate=>'sha256:'.('0' x 64)) if $brief eq 'Missing';
    my $input = File::Temp->new;
    print {$input} "# Field guide\n\nLook north.\n";
    seek $input,0,0 or die $!;
    open STDIN,'<&',$input or die $!;
    my $stored = decode_json(read_cmd($cli,qw(executor put)));
    result('submitted',candidate=>$stored->{ref});
}
if ($visit eq 'implement') {
    my $repair = @{$r->{history}} && $r->{history}[-1]{refs}{gap};
    open my $f,'>','greet' or die $!;
    print {$f} "#!/bin/sh\n", $repair ? "echo hello\n" : "echo incorrect\n";
    close $f;
    chmod 0755,'greet' or die $!;
    system(qw(git add greet)) == 0 or die;
    system(qw(git commit -qm candidate)) == 0 or die;
    chomp(my $oid = read_cmd(qw(git rev-parse HEAD)));
    result('submitted',candidate=>$oid);
}
die unless $ENV{SERVITOR_READ_ONLY};
my $candidate = $r->{refs}{candidate};
my $proof;
if ($kind eq 'document') {
    result('verified') if $r->{sequence} == 1 && $brief ne 'Missing';
    $proof = $brief eq 'Missing' ? 'missing' : read_cmd($cli,'executor','get',$candidate);
} else {
    die unless read_cmd(qw(git rev-parse HEAD)) eq "$candidate\n";
    $proof = read_cmd('./greet');
}
my $pass = $kind eq 'software' ? $proof eq "hello\n" : $proof =~ /Look north/;
my $report = {version=>1,candidate=>$candidate,spec=>$r->{initial_refs}{spec},
    observations=>[{obligations=>$r->{delivery_check}{obligations},
        outcome=>$pass ? 'pass' : 'fail',detail=>"Observed $proof"}]};
result('verified',verification=>JSON::PP->new->encode($report));
SCRIPT
    is(one('step')->{status},'idle','examples are dormant');
}
sub approve {
    my ($op,$body) = @_;
    $ENV{BRIEF}=$body;
    put('brief',{id=>$op,title=>'Deliver',brief=>$body});
    my $run = one(qw(project brief --file brief))->{authorization_id};
    ok($run,'objective has a measured Run');
    my $step = until_event('decision_requested');
    my $question = one(qw(workflow decision show --id),$step->{decision});
    is($question->{request}{preview},$body,'exact text inspected');
    put('approval',{expected=>$question->{visit},subject=>$question->{request}{subject},
        operation_id=>"approve-$op",choice=>'approve'});
    one(qw(workflow decision respond --id),$question->{id},qw(--file approval));
    my $start = until_event('subscription_started');
    my $spec = (rows(qw(telos event list)))[-1]{subject};
    until_event('selection_activated');
    until_event('transition_receipt');
    my $choice = (rows(qw(workflow transition history --id),$start->{instance}))[-1];
    my $id = decode_json($choice->{refs}{successors})->[0]{instance};
    is(one(qw(workflow instance show --id),$id)->{authorization_id},$run,'same Run');
    return ($spec,$id,$run);
}

for my $kind (qw(document software)) {
    local $ENV{KIND}=$kind;
    setup($kind);
    my ($spec,$child,$run) = approve('first',$kind eq 'document' ? 'Write a guide.' : 'Make ./greet print hello.');
    my @status = (qw(project deliveries --spec),$spec);
    is(one(@status)->{status},'incomplete','selection alone is not delivery');
    is(one(@status)->{workflows}[0]{instance},$child,'report follows the exact handoff');
    my ($id) = $spec =~ /^telos:spec:(.+):1$/;
    put('newer','Different requirements.');
    one(qw(telos spec publish --id),$id,qw(--expected 1 --body-file newer));
    until_event('idle');
    my $trace = one(qw(executor trace),$child);
    my $history = $trace->{history};
    is_deeply([map { $_->{name} } @$history],$kind eq 'document'
        ? [qw(submit repeat accept)] : [qw(submit revise submit accept accept)],'appropriate follow-up') or diag explain $history;
    is($trace->{instance}{outcome},'succeeded','verified delivery completed');
    my $delivery = decode_json($history->[-1]{refs}{delivery});
    is($delivery->{spec},$spec,'verified against approved Spec');
    is($delivery->{status},'verified','terminal result has evidence');
    is(scalar rows(qw(workflow decision list --open)),0,'no additional operator decision');
    my $report = one(@status);
    is($report->{status},'verified','all selected outputs verified');
    my $item = $report->{workflows}[0];
    is($item->{authorization_id},$run,'report retains Run');
    is($item->{deliverable}{ref},$delivery->{candidate},'concrete output recorded');
    is_deeply([map { $_->{status} } @{$item->{checks}}],$kind eq 'document'
        ? [qw(incomplete verified)] : [qw(repair verified verified)],'full check history retained');
    is_deeply([map { $_->{spec} } @{$item->{checks}}],[($spec) x scalar @{$item->{checks}}],'each gap and check names the original revision');
    my @decisions = rows(qw(decision list --subject),$delivery->{candidate});
    ok(grep({ ($_->{spec_id}//'') eq $id && $_->{spec_revision} == 1 && $_->{observed_spec_revision} == 2 } @decisions),
        'evidence distinguishes approved and observed revisions');
    is(scalar rows(qw(project deliveries --spec),"telos:spec:$id:2"),0,'unapproved revision is not a delivery');
    if ($kind eq 'document') {
        ok(!-d '.git','no Git project required');
        open my $file,'-|',$cli,'executor','get',$item->{deliverable}{ref} or die $!;
        is(do { local $/; <$file> },"# Field guide\n\nLook north.\n",'finished document retrievable');
        close $file or die;
        like($item->{checks}[0]{gap},qr/Missing verification/,'settled omission triggered checking again');
        my ($missing,$who) = approve('second','Missing');
        until_event('idle');
        is(one(qw(workflow instance show --id),$who)->{outcome},'blocked','bounded follow-ups end with an open gap');
        my $absent = one(qw(project deliveries --spec),$missing);
        is($absent->{status},'incomplete','idle is not success');
        is(scalar @{$absent->{workflows}[0]{checks}},3,'two repair opportunities');
        like($absent->{workflows}[0]{gap},qr/missing/,'missing artifact reported');
        is(one(@status)->{status},'verified','earlier result stays attributable');
        my ($hash) = $delivery->{candidate} =~ /^sha256:(.*)/;
        my ($path) = glob "$dir/state/servitor/servitor/*/artifacts/$hash";
        put($path,'changed');
        is(one(@status)->{status},'incomplete','corrupt output is no longer available');
        is(one(@status)->{workflows}[0]{checks}[-1]{status},'verified','original evidence survives corruption');
    } else {
        isnt($history->[0]{refs}{candidate},$delivery->{candidate},'defect repaired on fresh commit');
        is($item->{checks}[1]{candidate},$item->{checks}[2]{candidate},'test and review cover the same revision');
        my $oid = $delivery->{candidate};
        like(qx(git show $oid:greet),qr/^echo hello$/m,'corrected implementation in delivered commit');
        is(qx(./greet),"hello\n",'executable works');

        # Only the project can add a publication target. Use the existing
        # verified fast-forward operation and never grant it to the designer.
        my $artifact = one(qw(workflow catalog))->{examples}{'software-delivery'}{artifact};
        my $def = $artifact->{definition};
        push @{$def->{states}},'publish';
        for my $edge (@{$def->{transitions}}) {
            $edge->{to}='publish' if $edge->{to} eq 'delivered';
        }
        push @{$def->{transitions}},{from=>'publish',to=>'delivered',name=>'land',
            requires=>[qw(candidate integrated_commit verification)]};
        $artifact->{policy}{states}{publish} = {publish_ref=>'refs/heads/preview',
            verification_ref=>'verification',outcomes=>{integrated=>'land'}};
        put('trusted.json',$artifact);
        system(qw(git branch preview)) == 0 or die;
        open my $reader,'<','.servitor/workflows.json' or die $!;
        my $registry = decode_json(do { local $/; <$reader> });
        close $reader;
        $registry->{workflows}{implementation}='trusted.json';
        put('.servitor/workflows.json',$registry);
        ok(one(qw(workflow check implementation))->{ok},'authority comes from project configuration');
        my ($release,$released) = approve('second','Publish the repaired executable to preview.');
        until_event('idle');
        my $published = one(qw(project deliveries --spec),$release);
        is($published->{status},'verified','verified branch delivery');
        my $output = $published->{workflows}[0]{deliverable};
        is($output->{target},'refs/heads/preview','delivery report identifies the authorized target');
        is(qx(git rev-parse preview),"$output->{ref}\n",'checked revision actually published');
    }
}
done_testing;
