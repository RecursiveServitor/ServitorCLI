#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use Runs ();
use StateDB ();
use WorkflowStore ();

my $tmp = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = "$tmp/state";
local $Runs::dir = "$tmp/state/servitor";
local $ENV{SERVITOR_CONTROL_PROJECT} = 'compensation-test';

sub wf {
    open my $fh,'-|',"$FindBin::Bin/../bin/servitor",'workflow',@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "workflow @_ failed\n";
    return @out;
}
sub history { [wf(qw(transition history --id),$_[0])] }
sub restore { WorkflowStore::compensate('restore_reading','batch-1',[@_]) }
sub rejected {
    my ($description,@batch) = @_;
    my $ok = eval { restore(@batch); 1 };
    ok(!$ok,$description) or diag('unexpectedly accepted compensation');
}

open my $file,'>',"$tmp/definition" or die $!;
print {$file} encode_json({initial=>'reading',states=>[qw(reading parked finished)],terminal=>['finished'],
    transitions=>[{name=>'park',from=>'reading',to=>'parked'},
                  {name=>'finish',from=>'parked',to=>'finished'}]});
close $file or die $!;
wf(qw(definition publish --id reading --expected 0 --file),"$tmp/definition");
my @batch;
for my $id (qw(left right extra)) {
    wf(qw(instance start --id),$id,qw(--definition reading --revision 1));
    wf(qw(transition apply --id),$id,qw(--expected 0 --name park --operation-id),"park-$id");
    push @batch,{id=>$id,sequence=>1,from=>'parked',to=>'reading',prior=>"park-$id",refs=>{}};
}
my ($left,$right,$extra) = @batch;
$left->{refs} = {note=>"reader's \x{3b1} checkpoint"};
my @reservation = ('--id','right','--expected',1,'--operation-id','owner');
wf(qw(transition reserve),@reservation);
rejected('one reserved sibling blocks the whole batch',$left,$right);
is(scalar @{history('left')},1,'no partial history');
wf(qw(transition release),@reservation);
rejected('stale predecessor',$left,{%$right,prior=>'other'});
rejected('arbitrary destination',$left,{%$right,to=>'finished'});
rejected('wrong current state',$left,{%$right,from=>'reading'});
rejected('duplicate member',$left,$left);
rejected('empty batch');
rejected('invalid sequence',$left,{%$right,sequence=>'1+0'});
rejected('invalid ref',$left,{%$right,refs=>{note=>''}});
is_deeply([map { $_->{sequence} } wf(qw(instance list))],[1,1,1],'rejections preserve all visits');

# Force a failure after the transitions and refs are inserted, during the
# final instance update. All three tables must roll back together.
my $db = WorkflowStore::database();
StateDB::transaction($db,"CREATE TRIGGER interrupt BEFORE UPDATE ON instances
    WHEN OLD.id='right' BEGIN SELECT RAISE(ABORT,'interrupted'); END;");
eval { restore($left,$right) };
like($@,qr/interrupted/,'the final update was interrupted');
StateDB::transaction($db,'DROP TRIGGER interrupt;');
is_deeply([map { $_->{sequence} } wf(qw(instance list))],[1,1,1],'rollback preserves visits');
is(scalar @{history('left')},1,'rollback removes appended history');
is_deeply(StateDB::query($db,'SELECT * FROM transition_refs;',1),[],'rollback removes new references');

restore($left,$right);
my $receipt = history('left');
is_deeply([map { $_->{name} } @$receipt],[qw(park restore_reading)],'compensation appends history');
is_deeply($receipt->[1]{refs},$left->{refs},'references survive encoding');
is(history('right')->[1]{operation_id},'batch-1','siblings share the operation');
restore($right,$left);
is_deeply(history('left'),$receipt,'reordered exact replay is a no-op');
rejected('partial replay',$left);
rejected('extended replay',$left,$right,$extra);
rejected('replay with new refs',$left,{%$right,refs=>{note=>'injected'}});
rejected('replay drops refs',{%$left,refs=>{}},$right);
rejected('replay changes refs',{%$left,refs=>{note=>'changed'}},$right);
rejected('replay changes original operation',{%$left,prior=>'other'},$right);
is_deeply(history('left'),$receipt,'original receipt is immutable');
is_deeply(history('right')->[1]{refs},{},'no injected references');
is(scalar @{history('extra')},1,'no new member on replay');

wf(qw(transition apply --id left --expected 2 --name park --operation-id park-again));
restore($left,$right);
my ($now) = wf(qw(instance show --id left));
is_deeply([@$now{qw(sequence state)}],[3,'parked'],'late replay does not rewind a later visit');
my $ok = eval { WorkflowStore::compensate('restore_reading','batch-2',[$extra,$left]); 1 };
ok(!$ok,'a different operation cannot restore a stale visit even at the same state');
is(scalar @{history('extra')},1,'stale sibling leaves other members untouched');
done_testing();
