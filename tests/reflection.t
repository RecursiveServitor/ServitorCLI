#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowResult ();
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME}="$tmp/state";
local $ENV{PATH}="$tmp:$ENV{PATH}";
system(qw(git init -q)) == 0 or die;
sub put { open my $f,'>:raw',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub call {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return wantarray ? @out : $out[0];
}
put('at',"#!/bin/sh\nexec /bin/sh\n");
put('codex',<<'MOCK');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
local $/;
my $input=<STDIN>;
my ($line)=$input =~ /^(\{"contracts".*\})$/m;
my $request=decode_json($line);
my ($path)=map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
die "missing read-only flag" unless grep { $_ eq 'read-only' } @ARGV;
my $c = $request->{reflection};
my ($id) = grep { ($c->{facts}{$_}{content}{body}//'') eq 'Provide usage.' } keys %{$c->{facts}};
die "missing spec" unless $id;
die "missing Work" unless grep { ($_->{content}{criteria}//'') eq 'Provide usage.' } values %{$c->{facts}};
my $p = {key=>'check-usage',operation=>'investigate',inputs=>[$id],benefit=>'Verify usage',gap=>'No output evidence',observation=>'Capture usage'};
my $d = {objective=>$id,evidence=>[],rationale=>'Usage is unverified.',assumptions=>['CLI only'],
    uncertainty=>['Output format'],reconsider=>'New output',proposals=>$c->{previous} ? [] : [$p]};
my $a = {version=>1,basis=>$request->{refs}{basis},dispositions=>[$d]};
open my $f,'>',$path or die $!;
print {$f} encode_json({result=>{assessed=>{refs=>{assessment=>encode_json($a)},extra_refs=>[]}}});
close $f or die;
MOCK
chmod 0700,'at','codex';
mkdir '.servitor';
mkdir '.servitor/providers';
symlink "$FindBin::Bin/../providers/codex",'.servitor/providers/reflection' or die $!;
sub select_policy {
    put('.servitor/workflows.json',encode_json({version=>1,workflows=>{audit=>shift}}));
}
sub settle {
    for (1..45) {
        my $r=call('step');
        die encode_json($r) if $r->{blocker} || ($r->{state}//'') eq 'failed' || ($r->{event}//'') eq 'blocked';
        return if ($r->{status}//'') eq 'idle';
    }
    die "Never settled";
}
select_policy('builtin:reflection');
ok(call(qw(workflow check audit))->{ok},'workflow check resolves project adapter');
put('spec','Provide usage.');
my $spec=call(qw(telos spec publish --title Usage --body-file spec));
call(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file spec --criteria-file spec));
settle();
my @history=call(qw(project reflections));
is(scalar @history,1,'one assessment');
my $record=$history[0];
my $a=$record->{assessment};
is($a->{dispositions}[0]{proposals}[0]{operation},'investigate','recommendation retained');
is($record->{snapshot},"snapshot:$a->{basis}",'assessment bound to immutable input');
my $snapshot=call(qw(project snapshot --ref),$record->{snapshot});
is($snapshot->{facts}[0][0],'spec','read pinned fact');
my @decisions=call(qw(workflow decision list --open));
is(scalar @decisions,0,'uncertainty does not open a decision');
open my $file,'<',"$FindBin::Bin/../workflows/reflection.json" or die $!;
my $copy=decode_json(do { local $/; <$file> });
$copy->{id}='second-opinion';
put('.servitor/copy.json',encode_json($copy));
select_policy('.servitor/copy.json');
settle();
@history=call(qw(project reflections));
is(scalar @history,2,'renamed copy starts once');
is_deeply($history[0]{assessment}{dispositions}[0]{proposals},[],'previous recommendation informs rest');
is($history[0]{snapshot},$record->{snapshot},'assessment history does not change the snapshot');
my @instances=call(qw(workflow instance list));
is(scalar @instances,2,'no proposed work dispatched');
is(call('step')->{status},'idle','remains quiet');
put('updated','Different purpose');
call(qw(telos spec publish --id),$spec->{id},qw(--expected 1 --body-file updated));
is_deeply(call(qw(project snapshot --ref),$record->{snapshot}),$snapshot,'new head leaves original snapshot intact');
my $input=call(qw(action show),$record->{action})->{data};
my ($original)=grep { $_->{fact}[0] eq 'spec' } values %{$input->{reflection}{facts}};
is($original->{content}{intent}{status},'unavailable','direct publication does not invent an interview');
is($original->{content}{body},'Provide usage.','record retains the earlier revision');
sub interpret {
    my ($change,$extra)=@_;
    my $copy=decode_json(encode_json($a));
    $change->($copy,$copy->{dispositions}[0],$copy->{dispositions}[0]{proposals}[0]);
    my $refs={assessment=>encode_json($copy),%{$extra//{}}};
    return WorkflowResult::interpret({refs=>$input->{refs}},
        {%$input,result=>{outcome=>'assessed',refs=>$refs}});
}
is(interpret(sub {})->{edge},'record','validated transition');
for my $case (
    ['unknown version',sub { $_[0]{version}=2 }],
    ['wrong basis',sub { $_[0]{basis}='a'x64 }],
    ['empty assessment',sub { $_[0]{dispositions}=[] }],
    ['unknown objective',sub { $_[1]{objective}='unknown' }],
    ['invented evidence',sub { $_[1]{evidence}=['unknown'] }],
    ['missing reconsideration condition',sub { $_[1]{reconsider}=' ' }],
    ['nontext rationale',sub { $_[1]{rationale}=123 }],
    ['duplicate key',sub { push @{$_[1]{proposals}},$_[2] }],
    ['unknown input',sub { $_[2]{inputs}=['unknown'] }],
    ['unsupported operation',sub { $_[2]{operation}='execute' }],
    ['extra field',sub { $_[2]{command}='run' }],
    ['unjustified question',sub { $_[2]{operation}='ask' }],
    ['unrelated result reference',sub {},{candidate=>'bad'}],
) {
    my $r=interpret(@$case[1,2]);
    ok($r->{failure} && !$r->{edge} && $r->{assessment_error},$case->[0]);
}
my $ask=interpret(sub {
    my $p=$_[2];
    delete @$p{qw(gap observation)};
    @$p{qw(operation conflict precedence)}=('ask','Speed versus detail','Both priorities given equal weight');
    $p->{options}=[{choice=>'Short',consequence=>'Faster'},{choice=>'Long',consequence=>'More detail'}];
});
is($ask->{edge},'record','a tradeoff can be recorded without asking yet');
my $db="$tmp/state/servitor/servitor.sqlite3";
my $project=StateDB::query($db,"SELECT quote(project) AS scope FROM project_snapshots",1)->[0]{scope};
is_deeply(Quiescence::snapshot($db,$project,$record->{snapshot}),$snapshot,'project scope matches');
{
    local $Runs::dir="$tmp/state/servitor";
    local $TelosObligations::db="$Runs::dir/telos.sqlite3";
    my $old=Reflection::context($db,$project,$input->{refs});
    is_deeply($old->{facts},$input->{reflection}{facts},'historical facts resolve exact revisions after a new spec');
}
eval { Quiescence::snapshot($db,"'other'",$record->{snapshot}) };
like($@,qr/missing or damaged/,'snapshot belongs to the project');
system('sqlite3',$db,"UPDATE project_snapshots SET body='{}'") == 0 or die;
eval { Quiescence::snapshot($db,$project,$record->{snapshot}) };
like($@,qr/missing or damaged/,'corrupt snapshot rejected');
done_testing();
