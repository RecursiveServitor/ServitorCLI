#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowResult ();
use WorkflowCheck ();
use TelosAuthority ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
my $json = JSON::PP->new->canonical;
sub put {
    my ($file,$body,$executable) = @_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$file or die $! if $executable;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($event) = @_;
    for (1..80) {
        my $step = one('step');
        my $got = $step->{event}//'';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery/;
    }
    die "Never reached $event\n";
}
sub choice { +{id=>$_[0],value=>$_[1],basis=>$_[2]} }
sub record {
    my ($kind) = @_;
    return {version=>1,decisions=>[
        {kind=>$kind,id=>'storage',value=>$kind eq 'delegated' ? 'Choose the store' : 'PostgreSQL',
            basis=>"Operator brief \x{2014} production"},
    ],technical=>[choice('storage','PostgreSQL','Existing tooling')]};
}
sub interpret {
    my ($handler,$inputs,$result) = @_;
    return WorkflowResult::interpret({definition=>'custom',refs=>$inputs,revision=>1},
        {outcomes=>{done=>'continue'},result_interpreters=>{done=>$handler},
            result=>{outcome=>'done',refs=>$result}});
}
my $sqlite = choice('storage','SQLite','Embedded deployment');
my $index = choice('index','btree','Look up invoices by date');
for my $kind (qw(requirement preference observation delegated)) {
    my $initial = {authority=>$json->encode(record($kind))};
    my $switch = {authority=>$json->encode(record('delegated')),technical=>$json->encode([$sqlite,$index])};
    my $result = interpret('telos.technical.v1',$initial,$switch);
    if ($kind eq 'requirement') {
        like($result->{authority_error},qr/storage.*conflicts/,'cannot substitute a different authority through result refs');
    } else {
        is($result->{edge},'continue',"a $kind entry allows another store");
    }
    my $allowed = {technical=>$json->encode([@{record($kind)->{technical}},$index])};
    is(interpret('telos.technical.v1',$initial,$allowed)->{edge},'continue',"index choice stays delegated with $kind");
}
my $contracts = $json->encode({version=>1,entities=>[
    {id=>'ledger',kind=>'system',operator=>'Store invoices',technical=>['storage'],depends_on=>[]}
],retired=>[]});
like(interpret('telos.technical.v1',{contracts=>$contracts,authority=>$json->encode(record('delegated'))},
    {technical=>$json->encode([$index])})->{authority_error},qr/Missing technical choice 'storage'/,
    'technical override preserves topics referenced by a System');
my $prior = $json->encode(record('requirement'));
my $empty = $json->encode(TelosAuthority::empty());
like(interpret('telos.authority.v1',{base_authority=>$prior},{authority=>$empty})->{authority_error},
    qr/Missing prior decision/,'a requirement cannot silently disappear');
is(interpret('telos.authority.v1',{base_authority=>$prior},{authority=>$json->encode(record('delegated'))})->{edge},
    'continue','an explicit proposed release can go to review');
for my $bad (undef,'{}','{',{version=>1,decisions=>[],technical=>[$index,$index]},record('inferred'),
        {version=>1,decisions=>[],technical=>[choice('x','foo',"two\nlines")]},
        {version=>1,decisions=>record('requirement')->{decisions},technical=>[$sqlite]}) {
    my $checked = interpret('telos.authority.v1',{}, {authority=>ref $bad ? $json->encode($bad) : $bad});
    ok($checked->{failure} && !$checked->{edge},'invalid or contradictory record stays on this visit');
}

# Two projects use renamed workflows and the same attempted technical change.
put("$dir/at","#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
for my $kind (qw(delegated requirement)) {
    mkdir "$dir/$kind" or die $!;
    chdir "$dir/$kind" or die $!;
    local $ENV{FIXTURE} = "$dir/$kind";
    put('fixture',<<'SCRIPT',1);
#!/bin/sh
cat >/dev/null
cp "$FIXTURE/result" "$SERVITOR_RESULT_FILE"
SCRIPT
    one(qw(init --provider mock --executable fixture --subscription));
    put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'discover'},workflows=>{
        discover=>'.servitor/workflows/telos.json',spec=>'.servitor/workflows/spec.json',
        arrange=>'.servitor/workflows/setup.json',implementation=>'.servitor/examples/draft-review.json'},
        installation=>{map { $_=>{executor_profiles=>['default']} } qw(implementation supplement improvement)}});
    my $decision = record($kind);
    my $brief = $kind eq 'delegated' ? 'Choose the store.' : 'Production must use PostgreSQL.';
    put('brief',{id=>'intro',title=>'Ledger',brief=>"Save invoices. $brief"});
    put('result',{outcome=>'ready',refs=>{contracts=>$contracts,authority=>$json->encode($decision),intent=>'Save invoices',
        basis=>$brief,deliverables=>'A ledger'}});
    one(qw(project brief --file brief));
    my $writer = until_event('successor_started')->{detail};
    put('result',{outcome=>'propose',refs=>{draft=>'Save invoices.',authority=>$empty}});
    until_event('decision_requested');
    my $review = one(qw(workflow decision list --id),$writer,'--open');
    my $text = $review->{request}{preview};
    like($text,$kind eq 'delegated' ? qr/Delegated  storage = Choose the store/ : qr/Required  storage = PostgreSQL/,
        'review uses the Telos record despite forged writer extras');
    unlike($text,qr/Existing tooling/,'delegated technical rationale stays out of the approval');
    put('approval',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>'sign',choice=>'approve'});
    one(qw(workflow decision respond --id),$review->{id},qw(--file approval));
    my $setup = until_event('subscription_started')->{instance};
    my $id = one(qw(project specification))->{spec_id};
    my $published = one(qw(telos spec show --id),$id);
    is($published->{body},$text,'approved bytes published exactly');
    is_deeply($published->{authority},$decision,'same revision stores the decision record and technical basis');
    my $initial = one(qw(workflow instance show --id),$setup)->{refs};
    is_deeply($json->decode($initial->{authority}),$decision,'renamed subscriber pins the exact authority');
    is_deeply($json->decode($initial->{contracts}),$published->{contracts},'subscriber pins approved contracts');
    my ($status,undef,$err) = WorkflowCheck::command('',$cli,qw(telos spec publish --id),$id,qw(--expected 1 --body-file brief));
    ok($status && $err =~ /missing_prior_authority/,'unstructured amendment cannot erase the decision');
    put('result',{outcome=>'ready',refs=>{plan=>$json->encode({selections=>['implementation'],rationale=>'Record invoices'}),
        technical=>$json->encode([$sqlite,$index])}});
    if ($kind eq 'requirement') {
        until_event('transition_receipt');
        my $rejected = (rows(qw(workflow transition history --id),$setup))[-1];
        like($rejected->{refs}{diagnostic},qr/storage.*conflicts/,'autonomous switch rejected before dispatch');
        is_deeply([keys %{$rejected->{refs}}],['diagnostic'],'rejected plan never reaches history');
        is(scalar rows(qw(workflow instance list)),3,'no implementation started');
        put('result',{outcome=>'ready',refs=>{plan=>$json->encode({selections=>['implementation'],rationale=>'Preserve storage'}),
            technical=>$json->encode([@{$decision->{technical}},$index])}});
    }
    until_event('selection_activated');
    until_event('transition_receipt');
    my ($child) = grep { ($_->{predecessor}{instance}//'') eq $setup } rows(qw(workflow instance list));
    my $refs = one(qw(workflow instance show --id),$child->{id})->{refs};
    is($refs->{contracts},$initial->{contracts},'implementation receives the pinned System');
    my $store = $kind eq 'requirement' ? $decision->{technical}[0] : $sqlite;
    is_deeply($json->decode($refs->{technical}),[$store,$index],'implementation receives the updated technical choices');
    is($refs->{spec_body},$text,'choice preserves the operator-facing Spec');
    is(scalar rows(qw(workflow decision list)),1,'no extra operator approval');
    is(scalar rows(qw(telos event list)),1,'technical planning never republishes intent');
    put('next',{id=>'next',title=>'Change',brief=>'Show the balance.'});
    one(qw(project brief --file next));
    my $follow = one(qw(workflow instance show --id next))->{refs};
    is($follow->{base_contracts},$initial->{contracts},'next brief inherits the pinned System');
    is_deeply($json->decode($follow->{base_authority}),$decision,'later brief inherits the decision record');
}
done_testing;
