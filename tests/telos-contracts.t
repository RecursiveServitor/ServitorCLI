#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use TelosContracts ();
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
my $authority = {version=>1,decisions=>[],technical=>[
    {id=>'rounding',value=>'Decimal',basis=>'Exact money amounts'}]};
sub entity {
    my ($id,$kind,$text,$depends,$technical) = @_;
    return {id=>$id,kind=>$kind,operator=>$text,depends_on=>$depends//[],technical=>$technical//[]};
}
sub graph { +{version=>1,entities=>[@_],retired=>[]} }
sub pin {
    my ($input,$base,$choices,$published) = @_;
    TelosContracts::snapshot($json->encode($input),$choices//$authority,$base//graph(),$authority,$published);
}
my $ledger = entity('ledger','system',"Round once \x{2014} per invoice.",[],['rounding']);
my $report = entity('report','feature','Show totals.',['ledger','import']);
my $import = entity('import','system','Read invoices.');
my $export = entity('export','feature','Download totals.',['ledger']);
my $shared = graph($ledger,$report,$import,$export);
my $base = pin($shared);
is_deeply(pin(graph()),graph(),'an exploratory draft needs no invented structure');
is_deeply(pin(graph(reverse @{$shared->{entities}}),$base),$base,'order has no effect on revisions');
is_deeply(pin($base,undef,undef,1),$base,'the controller accepts its own revision assignments');
my $changed = pin($shared,$base,{%$authority,technical=>[{%{$authority->{technical}[0]},basis=>'Avoid float drift'}]});
is_deeply([map { $_->{revision} } @{$changed->{entities}}],[1,1,2,1],'only the contract citing the changed choice advances');
# A format-only amendment must preserve the reviewed bytes exactly.
{
    my $prose = "Invoice totals \x{2014} due today.\n";
    my $rule = {id=>'rounding',kind=>'delegated',value=>'Choose the method',basis=>'Operator delegates'};
    my $first = {%$authority,decisions=>[$rule]};
    my $next = {%$first,technical=>[{%{$first->{technical}[0]},basis=>'Avoid float drift'}]};
    my $published = $prose . TelosContracts::appendix($base) . TelosAuthority::appendix($first);
    my $initial = {spec_id=>'accounts',base_revision=>'1',base_body=>$published,
        base_authority=>$json->encode($first),base_contracts=>$json->encode($base),
        authority=>$json->encode($next),contracts=>$json->encode($changed)};
    my $refs = {reuse_revision=>'1'};
    TelosContracts::reuse_prose({refs=>$initial},$refs);
    is($refs->{draft},$published,'a technical amendment keeps review bytes and terminal LF unchanged');
    is(TelosContracts::project_prose($prose,graph(),$authority),$prose,'no generated section to remove');
    for my $bad (
        [{base_revision=>undef},{reuse_revision=>'1'},qr/pinned publication/],
        [{},{reuse_revision=>'2'},qr/exact revision/],
        [{},{reuse_revision=>'1',draft=>'override'},qr/only reuse_revision/],
        [{base_body=>$published.'tail'},{reuse_revision=>'1'},qr/Cannot recover/],
        [{base_contracts=>undef},{reuse_revision=>'1'},qr/pinned publication/]
    ) {
        eval { TelosContracts::reuse_prose({refs=>{%$initial,%{$bad->[0]}}},$bad->[1]) };
        like($@,$bad->[2],'fail closed on missing, inconsistent or ambiguous reuse inputs');
    }
}
my $retired = pin({%{graph($ledger,$report,$import)},retired=>['export']},$base);
for my $bad (
    [graph($ledger,$ledger),undef,qr/Repeated/],
    [graph($report),undef,qr/Unknown dependency/],
    [graph({%$ledger,depends_on=>['ledger']}),undef,qr/itself/],
    [graph({%$ledger,technical=>['unknown']}),undef,qr/Unknown technical/],
    [graph({%$ledger,depends_on=>['a','a']}),undef,qr/Duplicate/],
    [graph({%$ledger,operator=>"hide\x08this"}),undef,qr/operator text/],
    [graph({%$ledger,revision=>3}),undef,qr/fields/],
    [graph(),$base,qr/Missing contract/],
    [{%$shared,retired=>['export']},$retired,qr/Repeated or retired/],
    [$shared,$retired,qr/Retired IDs/],
    [graph({%$ledger,kind=>'feature'}),$base,qr/kind/],
    [{%{graph($report,$import,$export)},retired=>['ledger']},$base,qr/Unknown dependency/]
) {
    eval { pin(@$bad[0,1]) };
    like($@,$bad->[2],'invalid proposal rejected');
}
eval { pin($changed,undef,undef,1) };
like($@,qr/Incorrect revision/,'review rejects a forged revision');

put("$dir/at","#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
for my $route (qw(inline separate)) {
    mkdir "$dir/$route" or die $!;
    chdir "$dir/$route" or die $!;
    local $ENV{FIXTURE} = "$dir/$route";
    put('fixture',<<'SCRIPT',1);
#!/bin/sh
cat >/dev/null
cp "$FIXTURE/result" "$SERVITOR_RESULT_FILE"
SCRIPT
    one(qw(init --provider mock --executable fixture --subscription));
    my $registry = {explore=>'builtin:explore',work=>'builtin:work',telos=>'.servitor/workflows/telos.json',spec=>'.servitor/workflows/spec.json'};
    if ($route eq 'separate') {
        $registry->{partition} = 'builtin:decompose';
        open my $fh,'<:raw',$registry->{telos} or die $!;
        my $artifact = decode_json(do { local $/; <$fh> });
        close $fh;
        my $states = $artifact->{policy}{states};
        $states->{interpret}{prompt} = 'Determine intent and authority. Leave decomposition to the next visit.';
        $states->{interpret}{result_interpreters}{ready} = 'telos.authority.v1';
        my ($ready) = grep { $_->{name} eq 'ready' } @{$artifact->{definition}{transitions}};
        $ready->{requires} = [qw(intent basis deliverables authority)];
        $states->{handoff}{handoff}{selection} = 'partition';
        delete $states->{handoff}{handoff}{inputs}{contracts};
        put($registry->{telos},$artifact);
    }
    put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'telos'},workflows=>$registry});
    if ($route eq 'separate') {
        ok(one(qw(workflow check telos))->{ok},'configured interview validates');
        ok(one(qw(workflow check partition))->{ok},'configured split validates');
    }
    my $id;
    for my $rev (1..($route eq 'inline' ? 1 : 2)) {
        my $brief = $rev == 1 ? 'Read invoices and show and export totals.' : 'Round per line instead.';
        put('brief',{id=>"intro-$rev",title=>'Ledger',brief=>$brief});
        my $refs = {authority=>$json->encode($authority),intent=>$brief,basis=>'Brief',deliverables=>'Report'};
        $refs->{contracts} = $json->encode(graph(entity('totals','feature',$brief,[],['rounding']))) if $route eq 'inline';
        put('result',{outcome=>'ready',refs=>$refs});
        one(qw(project brief --file brief));
        my $writer = until_event('successor_started')->{detail};
        if ($route eq 'separate') {
            if ($rev == 1) {
                put('result',{outcome=>'ready',refs=>{contracts=>$json->encode(graph($report))}});
                until_event('transition_receipt');
                my $retry = (rows(qw(workflow transition history --id),$writer))[-1];
                like($retry->{refs}{diagnostic},qr/Unknown dependency/,'correct the split without operator intervention');
            }
            my $proposal = $rev == 1 ? $shared : graph({%$ledger,operator=>$brief},$report,$import,$export);
            put('result',{outcome=>'ready',refs=>{contracts=>$json->encode($proposal),authority=>'forged'}});
            $writer = until_event('successor_started')->{detail};
        }
        put('result',$rev == 2 ? {outcome=>'reuse_prose',refs=>{reuse_revision=>'1'}} :
            {outcome=>'propose',refs=>{draft=>"Invoice totals.\n",contracts=>'forged'}});
        until_event('decision_requested');
        my $review = one(qw(workflow decision list --id),$writer,'--open');
        my $text = $review->{request}{preview};
        like($text,$route eq 'inline' ? qr/Feature totals/ : qr/System ledger/,'review reflects workflow boundaries');
        unlike($text,qr/Decimal|Exact money/,'technical choices stay separate');
        is($text,"Invoice totals.\n" . TelosContracts::appendix(pin(graph({%$ledger,operator=>$brief},$report,$import,$export),$base)),
            'reuse preserves the original LF and regenerates the revised System appendix') if $rev == 2;
        put('approval',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>"sign-$rev",choice=>'approve'});
        one(qw(workflow decision respond --id),$review->{id},qw(--file approval));
        until_event('transition_receipt');
        $id //= one(qw(project specification))->{spec_id};
        my $published = one(qw(telos spec show --id),$id);
        is($published->{body},$text,'publishes exactly what was approved');
        is($published->{revision},$rev,'one Project revision per review');
        is_deeply($published->{authority},$authority,'the split preserves interview authority');
        my $all = one(qw(telos spec contracts --id),$id);
        is_deeply([map { $_->{id} } @{$all->{entities}}],
            $route eq 'inline' ? ['totals'] : [qw(export import ledger report)],'same brief with different decomposition');
    }
    next if $route eq 'inline';
    my $ledger_view = one(qw(telos spec contracts --id),$id,qw(--entity ledger))->{entities}[0];
    is_deeply($ledger_view->{required_by},[{id=>'export',revision=>1},{id=>'report',revision=>1}],'two Features share the System');
    is_deeply($ledger_view->{technical},$authority->{technical},'technical choices resolve with basis');
    for my $rev (1,2) {
        my $item = one(qw(telos spec contracts --id),$id,'--revision',$rev,qw(--entity report))->{entities}[0];
        is_deeply($item->{depends_on},[{id=>'import',revision=>1},{id=>'ledger',revision=>$rev}],'one Feature spans exact System revisions');
    }
    my ($status,undef,$err) = WorkflowCheck::command('',$cli,qw(telos spec publish --id),$id,qw(--expected 2 --body-file brief));
    ok($status && $err =~ /missing_prior_contracts/,'a direct amendment cannot drop existing contracts');
}
done_testing;
