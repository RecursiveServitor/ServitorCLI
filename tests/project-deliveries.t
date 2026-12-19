#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use IPC::Open3;
use JSON::PP qw(decode_json encode_json);
use Test::More;

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
require TelosObligations;

my $target = 'abcdef01-2345-6789-abcd-ef0123456789';
my $other = '0bcdef01-2345-6789-abcd-ef0123456789';
my $project = TelosObligations::project();

# Seed a fixed publication history in the real Telos schema. The report
# must keep sequence order even when unrelated and excluded rows intervene.
TelosObligations::transact(<<"SQL");
INSERT INTO specs VALUES
    ('$target',$project,'Target',1,4),
    ('$other',$project,'Unrelated',1,1);
INSERT INTO spec_revisions VALUES
    ('$target',1,'Original requirements',1),
    ('$other',1,'Unrelated requirements',2),
    ('$target',2,'Amended requirements',3),
    ('$target',3,'Unapproved requirements',4),
    ('$target',4,'Legacy requirements',5);
INSERT INTO delivery_admissions(project,id,interview,approval,proposal,spec_id,revision,target)
    VALUES ($project,'legacy-admission','legacy-publisher','legacy-approval','proposal',
        '$target',4,'refs/heads/delivery');
INSERT INTO publications(project,spec_id,revision,operation_id,instance,visit,approval,admission) VALUES
    ($project,'$target',1,'target-1','publisher-1',3,'approval-1',NULL),
    ($project,'$other',1,'other-1','other-publisher',3,'other-approval',NULL),
    ($project,'$target',2,'target-2','publisher-2',3,'approval-2',NULL),
    ($project,'$target',3,NULL,NULL,NULL,NULL,NULL),
    ($project,'$target',4,'legacy-admission','legacy-publisher',3,'legacy-approval','legacy-admission');
SQL

sub capture_cli {
    my $stderr = File::Temp->new(DIR=>$dir);
    my $pid = open3(my $in,my $out,'>&' . fileno($stderr),$cli,@_);
    close $in or die $!;
    binmode $out, ':raw';
    local $/;
    my $stdout = <$out> // '';
    close $out or die $!;
    waitpid($pid,0) == $pid or die $!;
    my $status = $?;
    seek($stderr,0,0) or die $!;
    return ($status,$stdout,scalar(<$stderr>) // '');
}

sub successful_stdout {
    my ($status,$stdout,$stderr) = capture_cli(@_);
    is($status,0,"@_ exits zero");
    is($stderr,'',"@_ leaves stderr empty");
    return $stdout;
}

my @events = map { decode_json($_) } split /\n/, successful_stdout(qw(telos event list));
my ($first,$unrelated,$second,$unapproved,$legacy) = map { $_->{subject} } @events;
is_deeply([map { $_->{subject} } @events],
    ["telos:spec:$target:1","telos:spec:$other:1",map { "telos:spec:$target:$_" } 2..4],
    'fixture contains all five publications in sequence order');
is($events[3]{approval},undef,'unapproved publication has no approval');
is($events[4]{approval},'legacy-approval','legacy publication has an approval');
is($events[4]{admission},'legacy-admission','legacy publication has an admission');

my @deliveries = qw(project deliveries);
my @raw = split /(?<=\n)/, successful_stdout(@deliveries);
my @reports = map { decode_json($_) } @raw;
is_deeply([map { $_->{spec} } @reports],[$first,$unrelated,$second],
    'unfiltered report contains exactly the eligible publications in sequence order');
is($reports[2]{status},'incomplete','approved amendment with no execution is incomplete');
is_deeply($reports[2]{workflows},[],'approved amendment has no recorded execution');
is($reports[2]{gap},'No selected execution recorded.','approved amendment reports the open gap');

my %target_ref = map { $_=>1 } ($first,$second);
my $expected = join '', grep { $target_ref{decode_json($_)->{spec}} } @raw;
for my $uuid ($target,uc($target),'AbCdEf01-2345-6789-aBcD-eF0123456789') {
    is(successful_stdout(@deliveries,'--spec-id',$uuid),$expected,
        "UUID $uuid returns the same raw target lines in sequence order");
}
is(successful_stdout(@deliveries,'--spec-id',$target,'--spec-id',uc($target)),$expected,
    'repeating the same UUID with different case is harmless');
is(successful_stdout(@deliveries,'--spec',$second),$raw[2],
    'exact approved revision matches its original raw line');
is(successful_stdout(@deliveries,'--spec',$unapproved),'',
    'exact unapproved revision is excluded');
is(successful_stdout(@deliveries,'--spec',$legacy),'',
    'exact legacy revision is excluded despite approval');
is(successful_stdout(@deliveries,'--spec-id','01234567-89ab-cdef-0123-456789abcdef'),'',
    'unknown valid UUID has empty stdout');

for my $case (
    ['non-UUID', qr/--spec-id.*UUID/, '--spec-id','invalid'],
    ['non-hex digit', qr/--spec-id.*UUID/, '--spec-id','gbcdef01-2345-6789-abcd-ef0123456789'],
    ['wrong group length', qr/--spec-id.*UUID/, '--spec-id','abcdef0-2345-6789-abcd-ef0123456789'],
    ['missing hyphens', qr/--spec-id.*UUID/, '--spec-id','abcdef0123456789abcdef0123456789'],
    ['trailing newline', qr/--spec-id.*UUID/, '--spec-id',"$target\n"],
    ['revision reference', qr/--spec-id.*UUID/, '--spec-id',$first],
    ['invalid then valid UUID', qr/--spec-id.*UUID/, '--spec-id','invalid','--spec-id',$target],
    ['conflicting UUIDs', qr/conflicting --spec-id/i, '--spec-id',$target,'--spec-id',$other],
    ['conflict between matches', qr/conflicting --spec-id/i, '--spec-id',$target,"--spec-id=$other",'--spec-id',$target],
    ['missing value', qr/spec-id.*requires an argument/i, '--spec-id'],
    ['exact then UUID', qr/--spec and --spec-id are mutually exclusive/, '--spec',$first,'--spec-id',$target],
    ['UUID then exact', qr/--spec and --spec-id are mutually exclusive/, '--spec-id',$target,'--spec',$first],
) {
    my ($label,$diagnostic,@args) = @$case;
    my ($status,$stdout,$stderr) = capture_cli(@deliveries,@args);
    isnt($status >> 8,0,"$label exits nonzero");
    like($stderr,$diagnostic,"$label emits a diagnostic on stderr");
    is($stdout,'',"$label leaves stdout empty");
}
like(successful_stdout(qw(project --help)),
    qr/^  project deliveries \[--spec REF \| --spec-id UUID\]$/m,
    'CLI help advertises mutually exclusive filters');
# Put an inherited approval on another page. Repeated identifiers in a
# separate Spec or a legacy admission must not become its origin.
TelosObligations::transact(<<"SQL");
UPDATE specs SET current_revision=105 WHERE id='$target';
WITH RECURSIVE seq(n) AS (SELECT 5 UNION ALL SELECT n+1 FROM seq WHERE n<105)
INSERT INTO spec_revisions SELECT '$target',n,'Retained requirement',n FROM seq;
INSERT INTO publications(project,spec_id,revision,operation_id,instance,visit,approval)
    SELECT $project,'$target',revision,'op-'||revision,'source-'||revision,1,
        CASE revision WHEN 103 THEN 'other-approval' WHEN 104 THEN 'legacy-approval'
            WHEN 105 THEN 'approval-2' END
    FROM spec_revisions WHERE spec_id='$target' AND revision>=5 ORDER BY revision;
SQL
my @history = map { decode_json($_) } split /\n/, successful_stdout(@deliveries,'--spec-id',$target);
ok(!exists $history[-3]{approval_spec},'approval origin stays inside its Spec');
ok(!exists $history[-2]{approval_spec},'legacy admission is excluded');
is($history[-1]{approval_spec},$second,'the previous page holds the original approval');
my $single = decode_json(successful_stdout(@deliveries,'--spec',$history[-1]{spec}));
is_deeply($single,$history[-1],'filtering retains the same cross-page origin');
require ProjectDeliveries;
{
    no warnings qw(once redefine);
    my $ref = 'telos:work:request:1';
    my $request = '{"criteria":"match all rows"}';
    my $verification = encode_json({requested_work=>$ref,work_digest=>DeliveryEvidence::work_digest($request)});
    my $item = {instance=>'one',requested_work=>$ref,status=>'verified',
        checks=>[{verification=>$verification,requested_work=>$ref,spec=>$first,action=>'review',candidate=>'result'}]};
    my $sibling = {%$item,instance=>'two',status=>'incomplete',
        checks=>[{%{$item->{checks}[0]},action=>'tests'}]};
    local *ProjectDeliveries::reports = sub { return {workflows=>[$item,$sibling,{status=>'incomplete'}]} };
    eval { ProjectDeliveries::work_checks('db',$project,$first,$ref,$request) };
    like($@,qr/every selection/,'partial delivery cannot accept the request');
    $sibling->{status} = 'verified';
    {
        local $sibling->{checks}[0]{verification} = '{}';
        eval { ProjectDeliveries::work_checks('db',$project,$first,$ref,$request) };
        like($@,qr/does not cover/,'historical report without Work cannot authorize a new acceptance');
    }
    my @checks = ProjectDeliveries::work_checks('db',$project,$first,$ref,$request);
    is_deeply([map { $_->{action} } @checks],[qw(review tests)],'cite each sibling and ignore unrelated work');
    $sibling->{checks}[0]{requested_work} = 'telos:work:request:2';
    eval { ProjectDeliveries::work_checks('db',$project,$first,$ref,$request) };
    like($@,qr/every selection/,'mismatched Work binding cannot authorize acceptance');
}
done_testing;
