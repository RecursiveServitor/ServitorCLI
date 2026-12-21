#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use PortableSpecification ();
use SpecificationComparison ();
use SpecificationDiff ();
use TelosAuthority ();
use TelosContracts ();

my $prose = "# Øresund\n\n## Decision authority\n\nAn ordinary heading in the narrative.  \n";
sub document {
    my ($rev,$prior,$decisions,$technical,$entities,$retired) = @_;
    my $base = $prior ? $prior->{contracts} : TelosContracts::empty();
    my $previous = $prior ? $prior->{authority} : TelosAuthority::empty();
    my $auth = TelosAuthority::validate({version=>1,decisions=>$decisions,technical=>$technical},$previous);
    my $graph = TelosContracts::snapshot(TelosContracts::serialize({version=>1,entities=>$entities,retired=>$retired}),
        $auth,$base,$previous,0);
    my $body = $prose.TelosContracts::appendix($graph).TelosAuthority::appendix($auth);
    return PortableSpecification::from_publication('market',{id=>'spec',title=>'Øresund',revision=>$rev,
        authority=>$auth,contracts=>$graph,body=>$body});
}
sub render {
    my ($a,$b) = @_;
    return SpecificationDiff::render({discussion_revision=>$a->{revision},current_revision=>$b->{revision},
        current=>$b,status=>'revision_changed',changes=>SpecificationComparison::compare($a,$b)});
}
my $label = {id=>'label',kind=>'preference',value=>'Paid',basis=>'Requested'};
my $units = {id=>'units',kind=>'delegated',value=>'Choose units',basis=>'Operator delegates'};
my $storage = {id=>'units',value=>'Cents',basis=>'Exact arithmetic'};
my $log = {id=>'log',value=>'Local',basis=>'No service'};
my $ledger = {id=>'ledger',kind=>'system',operator=>'Store payouts.',technical=>['units'],depends_on=>[]};
my $receipt = {id=>'receipt',kind=>'feature',operator=>"One receipt.\nInclude €.",technical=>[],depends_on=>['ledger']};
my $archive = {%$receipt,id=>'archive',operator=>'Keep a copy.'};
my $unchanged = {%$receipt,id=>'unaffected',operator=>'Unedited dependent.'};
my $a = document(1,undef,[$label,$units],[$storage,$log],[$ledger,$receipt,$archive,$unchanged],[]);
my $updated = {%$label,kind=>'requirement',value=>'Settled',basis=>'Agreed on review'};
my $money = {%$storage,value=>'Øre'};
my $mask = {id=>'mask',value=>'Last four',basis=>'Privacy'};
my $identity = {id=>'identity',kind=>'system',operator=>'Issue references.',technical=>['mask'],depends_on=>[]};
my $slip = {%$receipt,operator=>"One receipt.\nShow …0073.",depends_on=>['identity'],technical=>['mask']};
my $b = document(2,$a,[$units,$updated],[$money,$mask],[$ledger,$slip,$identity,$unchanged],['archive']);

my $original = TelosContracts::serialize([$a,$b]);
my $changes = SpecificationComparison::compare($a,$b);
ok(!exists $changes->{narrative},'generated appendices do not make a narrative change');
is_deeply($changes->{decisions},[
    {kind=>'decision',id=>'label',change=>'changed',fields=>[qw(basis kind value)],before=>$label,after=>$updated},
    {kind=>'decision',change=>'reordered',before=>[qw(label units)],after=>[qw(units label)]}],
    'authority changes carry both values and distinguish reordering');
is_deeply([map { [$_->{id},$_->{change}] } @{$changes->{technical}}],
    [[log=>'removed'],[mask=>'added'],[units=>'changed']],'technical choices include unassigned and scoped entries');
is_deeply([map { [$_->{id},$_->{change}] } @{$changes->{contracts}}],
    [[archive=>'retired'],[identity=>'added'],[ledger=>'changed'],[receipt=>'changed']],
    'retired, new and directly changed contracts only, sorted by ID');
my ($gone,$new,$system,$feature) = @{$changes->{contracts}};
is($gone->{before}{operator},'Keep a copy.','retired terms remain inspectable');
is_deeply($new->{after}{technical},['mask'],'new technical reference');
is_deeply($system->{edits},[{kind=>'technical',id=>'units',change=>'changed',fields=>['value']}],
    'resolved value can change with identical choice IDs');
is_deeply($feature->{edits},[
    {kind=>'operator',change=>'changed'},
    {kind=>'dependency',change=>'added',id=>'identity'},
    {kind=>'dependency',change=>'removed',id=>'ledger'},
    {kind=>'technical',change=>'added',id=>'mask'}],'operator text, dependencies and linked technical choices');
my $text = render($a,$b);
like($text,qr/Decision label .*?\- kind  preference\n\+ kind  requirement/s,'terminal identifies authority shift');
like($text,qr/^Technical choice units \(changed\)\n- value  Cents\n\+ value  Øre$/m,'old and new technical values');
like($text,qr/Feature archive \(retired, revision 1\)/,'retired feature');
like($text,qr/System identity \(added, revision 1\)/,'new system');
like($text,qr/System ledger \(revision 1 → 2\)\n  Technical choice units changed \(value\)/,'explains a choice-only amendment');
like($text,qr/^\+   Show …0073\.\n\+ dependency  identity\n- dependency  ledger\n\+ technical  mask$/m,
    'readable multiline contract and edge changes');
unlike($text,qr/unaffected|project\.md|## Systems/,'unchanged dependents and generated headings stay out');
is(TelosContracts::serialize([$a,$b]),$original,'comparison and formatting preserve both inputs');

my $c = document(3,$b,[$units,$updated],[$storage,$mask],[$ledger,$unchanged],['archive','identity','receipt']);
my $later = SpecificationComparison::compare($a,$c);
my %later = map { $_->{id}=>$_ } @{$later->{contracts}};
is($later{ledger}{change},'revision_only','reverted edit distinguished from new terms');
is($later{ledger}{after}{revision},3,'reverted contract retains the later revision');
is($later{identity}{change},'retired','retired ID added between endpoints remains visible');
like(render($a,$c),qr/identity \(introduced and retired between revisions\)/,'no invented contract kind');
is_deeply(SpecificationComparison::compare($c,$c),{decisions=>[],technical=>[],contracts=>[]},
    'already retired contracts do not reappear');

my $plain = {project_id=>'market',spec_id=>'spec',revision=>1,title=>'Plain',body=>$prose};
my $plain_changes = SpecificationComparison::compare($plain,$b);
ok(!exists $plain_changes->{narrative},'legacy prose retains an ordinary heading matching the appendix');
is($plain_changes->{decisions}[0]{change},'added','legacy to structured authority');
my $edited = {%$plain,revision=>2,body=>"$prose\x1b[31m€20.00"};
my $diff = render($plain,$edited);
like($diff,qr/\\x\{1B\}\[31m€20\.00/,'terminal controls escaped');
unlike($diff,qr/\x1b/,'no raw terminal escape');
like($diff,qr/No newline at end of file/,'missing newline is visible');
is(SpecificationComparison::compare($plain,$edited)->{narrative}{after},$edited->{body},'JSON preserves exact text');
eval { SpecificationComparison::compare($a,{%$b,body=>'broken'}) };
like($@,qr/disagrees/,'inconsistent generated appendix fails closed');
eval { SpecificationComparison::compare($a,{%$b,spec_id=>'another'}) };
like($@,qr/different Project/,'cannot compare different specifications');

eval { SpecificationComparison::compare($b,$a) };
like($@,qr/older target/,'older Workspace snapshot cannot masquerade as an advance');
eval { SpecificationComparison::compare($a,{%$a,digest=>'other'}) };
like($@,qr/conflicting copies/,'same revision with different content rejected');
my $wrong = {%$b,contracts=>{%{$b->{contracts}},retired=>[]}};
$wrong->{body} = $prose.TelosContracts::appendix($wrong->{contracts}).TelosAuthority::appendix($wrong->{authority});
eval { SpecificationComparison::compare($a,$wrong) };
like($@,qr/Missing retirement/,'cannot silently drop a contract from a portable snapshot');
my $altered = {%$a,revision=>2,authority=>{%{$a->{authority}},technical=>[$money,$log]}};
eval { SpecificationComparison::compare($a,$altered) };
like($@,qr/Inconsistent history for contract 'ledger'/,'choice-only change needs a contract advance');
done_testing();
