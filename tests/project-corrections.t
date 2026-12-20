#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp ();
use JSON::PP;
use Test::More;
use ProjectDeliveries ();

# Use the report reader with two different workflows for one selection.
# Actions and events are independently ordered. The correction's service
# finding was carried forward, so its original first observation comes last.
my $db = File::Temp->new;
my $json = JSON::PP->new->canonical;
my $ref = 'telos:work:fix:1';
my $spec = 'telos:spec:project:1';
my $request = '{"kind":"correction"}';
my %publication = (spec=>$spec,approval=>'approved',publication=>'publication',publisher=>'publisher');
my $refs = {%publication,technical=>'[]'};
my $work = {%$refs,requested_work=>$ref,work_request=>$request};
my $base = {instance=>'original',selection=>'implementation',definition=>'verify'};
my $fix = {instance=>'correction',selection=>'implementation',definition=>'repair'};
my @instances;
my @selections;
for my $target ($base,$fix) {
    my $name = $target->{instance};
    my $source = "setup-$name";
    my $inputs = $target == $base ? $refs : $work;
    push @instances,{id=>$source,refs=>$inputs},
        {id=>$name,definition=>$target->{definition},terminal=>1,outcome=>'succeeded',sequence=>2,
         state=>'delivered',refs=>$inputs,predecessor=>{instance=>$source,selection=>$target->{selection}}};
    push @selections,{instance=>$source,choice=>$json->encode({workflows=>[{
        selection=>$target->{selection},definition=>$target->{definition}}]}),
        successors=>$json->encode([{instance=>$name}])};
}
sub receipt {
    my ($client,@ids) = @_;
    my %scopes = (service=>['service'],client=>['client'],joint=>['client','service']);
    my (@coverage,@repositories,@findings,@observations);
    for my $id (@ids) {
        my $i = @findings;
        my $finding = {obligations=>[$id],outcome=>'pass',detail=>"checked $id"};
        push @findings,{index=>$i,%$finding};
        push @repositories,{index=>$i,repositories=>$scopes{$id}};
        push @coverage,{index=>$i,obligations=>[$id],entities=>['payout'],
            pins=>[{id=>'payout',relation=>'direct',revision=>1}]};
        push @observations,{%$finding,repositories=>$scopes{$id},entities=>['payout']};
    }
    my %binding = $client eq 'fixed' ? (requested_work=>$ref) : ();
    return {%publication,%binding,status=>'verified',kind=>'git_repositories',obligations=>\@ids,
        coverage=>\@coverage,repository_scope=>\@repositories,observations=>\@findings,
        snapshot=>{specification=>{commit=>'same'},repositories=>{service=>'same',client=>$client}},
        candidate=>$client,verification=>$json->encode({version=>1,spec=>$spec,candidate=>$client,
            %binding,work_digest=>DeliveryEvidence::work_digest($request),observations=>\@observations})};
}
my $old = receipt(qw(original service client joint));
my $new = receipt(qw(fixed client joint service));
my $review = {applicability=>'recheck',changed=>{client=>'fixed'},unavailable=>[]};
my $accepted = {ref=>$ref,id=>'delivery-after',record=>$request,
    note=>$json->encode(ProjectCorrections::note({instance=>'correction',checks=>[{%$new,action=>'after'}]}))};
my $sources = {accepted=>{after=>$accepted},order=>{before=>42,after=>43}};
my $waiting = [];
sub project {
    my ($historical) = @_;
    no warnings qw(once redefine);
    local *TelosObligations::publication_events = sub {
        return if $_[0];
        return {%publication,subject=>$spec,instance=>'publisher',sequence=>1};
    };
    local *TelosObligations::read_rows = sub { $waiting };
    local *TelosInterview::rows = sub { @instances };
    local *StateDB::query = sub { [@selections,
        {instance=>'original',id=>'before',sequence=>2,receipt=>$json->encode($old)},
        {instance=>'correction',id=>'after',sequence=>2,receipt=>$json->encode($new)}] };
    local *ProjectDeliveries::repository_review = sub {
        return $_[0]{candidate} eq 'original' ? $review : {applicability=>'unchanged'};
    };
    local *ProjectCorrections::sources = sub { die 'unexpected historical lookup' if $historical; $sources };
    my ($result) = ProjectDeliveries::reports("$db",'project',$spec,$historical ? {} : undef);
    return $result;
}
my $report = project();
is($report->{status},'verified','all selections accounted for');
ok(!exists $report->{gap},'no aggregate gap');
my $original = $report->{workflows}[0];
is($original->{status},'incomplete','original remains stale');
is($original->{covered_by}{evidence},'delivery-after','exact acceptance evidence');
is($original->{checks}[0]{candidate},'original','never replace original pins');
ok(!exists $original->{deliverable},'never advertise stale deliverable');
ok(!exists project(1)->{workflows}[0]{covered_by},'historical views skip current reconciliation');
{
    local $waiting->[0] = {spec=>$spec,ref=>'telos:work:pending:1'};
    is(project()->{status},'incomplete','pending Work still blocks the aggregate');
}
sub gap {
    my ($label) = @_;
    my $report = project();
    ok($report->{status} eq 'incomplete' && !exists $report->{workflows}[0]{covered_by},$label);
}
{ local $sources->{accepted} = {}; gap('no acceptance') }
{ local $sources->{order}{after} = 41; gap('earlier review') }
{ local $accepted->{note} = '{}'; gap('unrelated acceptance note') }
{ local $accepted->{ref} = 'another'; gap('different Work') }
{ local $new->{publication} = 'different'; gap('different publication') }
{ local $work->{technical} = '["changed"]'; gap('changed technical choices') }
{ local $old->{status} = 'unresolved'; gap('prior failure') }
{ local $new->{status} = 'unresolved'; gap('failed correction') }
{ local $review->{specification} = 'unavailable'; gap('missing specification') }
{ local $review->{unavailable} = ['service']; gap('missing repository') }
{ local $review->{changed}{client} = 'moved'; gap('moved again') }
{ local $old->{coverage}[0]{pins}[0]{revision} = 2; gap('different contract pin') }
{ local $old->{coverage}[0]{pins}[0]{relation} = 'dependency'; gap('indirect coverage') }
{ local $old->{coverage} = []; gap('legacy receipt without contract scope') }
{ local $new->{observations}[0]{outcome} = 'fail'; gap('no credit for failed observation') }
{ local $old->{obligations} = [qw(client service joint extra)]; gap('uncovered obligation') }
{ local $old->{repository_scope}[1]{repositories} = ['service']; gap('scope mismatch') }
{ local $old->{requested_work} = 'another'; gap('unrelated request') }
{
    local $old->{coverage}[0]{entities} = ['header'];
    gap('a different Feature cannot cover the obligation');
}
{
    my $twice = receipt(qw(original service client joint joint));
    local @{$old}{keys %$twice} = values %$twice;
    gap('one observation cannot replace two checks');
}
{
    local $new->{snapshot}{specification}{commit} = 'other';
    local $accepted->{note} = $json->encode(ProjectCorrections::note({instance=>'correction',checks=>[{%$new,action=>'after'}]}));
    gap('another Specification commit cannot substitute');
}
{
    local $fix->{selection} = 'other';
    local $instances[3]{predecessor}{selection} = 'other';
    local $selections[1]{choice} = $json->encode({workflows=>[$fix]});
    gap('unrelated selection on the same publication');
}
{
    my $claim = $json->decode($new->{verification});
    $claim->{candidate} = 'other';
    local $new->{verification} = $json->encode($claim);
    gap('verification targets another candidate');
}
{
    my $claim = $json->decode($new->{verification});
    delete $claim->{observations}[1]{repositories};
    local $new->{verification} = $json->encode($claim);
    gap('implicit repository scope cannot substitute for explicit integration');
}
{
    my $claim = $json->decode($new->{verification});
    $claim->{work_digest} = 'mismatch';
    local $new->{verification} = $json->encode($claim);
    gap('changed request digest');
}
done_testing;
