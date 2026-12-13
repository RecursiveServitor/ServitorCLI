#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Test::More;
use Reflection ();

local $Runs::dir = tempdir(CLEANUP=>1);
local $TelosObligations::db = "$Runs::dir/telos.sqlite3";
TelosObligations::transact(q{
    INSERT INTO specs VALUES('s','p','Example',0,1);
    INSERT INTO spec_revisions VALUES('s',1,'Approved draft',0);
    INSERT INTO delivery_admissions(project,id,interview,approval,proposal,spec_id,revision,target)
        VALUES('p','delivery','i','ok','digest','s',1,'branch');
});
my $db = WorkflowStore::database();
StateDB::transaction($db,q{
    INSERT INTO definitions VALUES('p','custom',1,'active',0);
    INSERT INTO states VALUES('p','custom',1,'active',0);
    INSERT INTO instances VALUES('p','i','custom',1,'active',4,0);
    INSERT INTO instance_refs VALUES('p','i','brief','Original request');
    INSERT INTO transitions VALUES
        ('p','i',1,'proposal','propose','active','active',0),
        ('p','i',2,'amend','revise','active','active',0),
        ('p','i',3,'ok','approve','active','active',0),
        ('p','i',4,'later','revise','active','active',0);
    INSERT INTO transition_refs VALUES
        ('p','i',1,'draft','Draft'),('p','i',1,'answer','Invented by executor'),
        ('p','i',2,'changes','Include examples'),('p','i',3,'candidate','digest'),
        ('p','i',4,'changes','Remove examples');
    INSERT INTO operator_decisions VALUES
        ('p','a','i',1,'{}','amend','{"text":"Include examples"}'),
        ('p','b','i',3,'{}','later','{"text":"Remove examples"}');
});
sub resolve {
    my ($project,$branch) = @_;
    my $facts = {receipt=>{fact=>['delivery','s',1,$branch,'commit','delivered']},
                 spec=>{fact=>['spec','s',1]}};
    Reflection::bind_intent($project,$facts);
    return $facts;
}
my $facts = resolve("'p'",'branch');
my $intent = $facts->{receipt}{content}{intent};
is($intent->{boundary},3,'exact approval bounds history even in a continuing workflow');
is($facts->{spec}{content}{intent}{delivery},'receipt','matching revision links to the delivery');
is_deeply([map { $facts->{$_}{content}{text} } @{$intent->{turns}}],
    ['Original request','Draft','Include examples'],'exclude fabricated answers and later decisions');
is_deeply([map { $facts->{$_}{content}{author} } @{$intent->{turns}}],
    [qw(operator interpreter operator)],'separate author roles');
is_deeply(resolve("'p'",'branch'),$facts,'stable references across reads');
is(resolve("'other'",'branch')->{receipt}{content}{intent}{status},'unavailable','project boundary');
is(resolve("'p'",'other')->{receipt}{content}{intent}{status},'unavailable','target boundary');
done_testing();
