#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowComposition ();
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;

sub item {
    my ($id,$priority,@requires) = @_;
    return {id=>$id,priority=>$priority,requires=>\@requires,resources=>[]};
}
sub bind_child { "round-0-$_[0]" }
my $source = [item('compare',10,'right','left'),item('right',0),item('left',0)];
my $items = WorkflowComposition::plan($source,\&bind_child);
is_deeply([map { $_->{id} } @$items],[qw(left right compare)],'ties and layers have stable order');
is_deeply(WorkflowComposition::plan([reverse @$source],\&bind_child),$items,'input order does not change binding');
ok(!exists $source->[0]{instance},'planning leaves the source alone');
for my $invalid (
    [item('a',1),item('a',2)], [item('a',1,'missing')], [item('a',1,'b'),item('b',2,'a')],
    [item('a',1,'b','b'),item('b',0)], [{%{item('a',1)},resources=>['gpu','gpu']}],
    [item('a','high')], [item('bad name',1)]
) {
    eval { WorkflowComposition::plan($invalid,\&bind_child) };
    ok($@,'reject malformed decomposition');
}
eval { WorkflowComposition::plan($source,sub {'collision'}) };
like($@,qr/duplicate child/,'two items cannot reuse a child');
my $free = {workers=>{},owners=>{}};
is(WorkflowComposition::decide([],{},$free,1)->{kind},'empty','no tasks is distinct from a successful join');
eval { WorkflowComposition::decide($items,{},$free,1) };
like($@,qr/Missing child/,'never silently recreate a missing child after activation');
my %waiting = map { $_->{instance}=>'pending' } @$items;
my ($left,$right,$compare) = map { $_->{instance} } @$items;
my $full = {workers=>{unrelated=>1},owners=>{}};
is(WorkflowComposition::decide($items,\%waiting,$full,1)->{kind},'wait','worker limit respected');
my $held = {workers=>{},owners=>{gpu=>{unrelated=>1}}};
my $exclusive = decode_json(encode_json($items));
$exclusive->[0]{resources}=['gpu'];
is(WorkflowComposition::decide($exclusive,\%waiting,$held,2)->{item}{id},'right','skip a busy resource');
my %states = (%waiting,$left=>'cancelled',$right=>'active');
is(WorkflowComposition::decide($items,\%states,$full,1)->{kind},'cancel','cancellation propagates without a worker');
$states{$left}='active';
is(WorkflowComposition::decide($items,\%states,$free,2)->{kind},'wait','recoverable failure keeps its dependent pending');
$states{$left}='failed';
$states{$right}='succeeded';
is(WorkflowComposition::decide($items,\%states,$free,2)->{kind},'failed','terminal failure cannot leave an unreachable join waiting forever');
$states{$right}='pending';
is(WorkflowComposition::decide($items,\%states,$full,1)->{kind},'wait','independent pending work still gets a turn');
is(WorkflowComposition::decide($items,\%states,$free,1)->{item}{id},'right','independent work can continue after failure');

# Exhaust the three-child state space. Include inconsistent snapshots such as
# downstream work finishing before its inputs, which must never permit a join.
my @states = qw(pending active succeeded failed cancelled);
my @errors;
my $checked = 0;
for my $first (@states) {
    for my $second (@states) {
        for my $third (@states) {
            my %seen = ($left=>$first,$right=>$second,$compare=>$third);
            my %busy = map { $_=>1 } grep { $seen{$_} eq 'active' } keys %seen;
            for my $limit (1,2) {
                for my $occupied (0,1) {
                    my $cap = {workers=>\%busy,owners=>$occupied ? {gpu=>{other=>1}} : {}};
                    my $op = WorkflowComposition::decide($exclusive,\%seen,$cap,$limit);
                    my $kind = $op->{kind};
                    my $case = "$first $second $third limit=$limit occupied=$occupied";
                    ++$checked;
                    my $complete = !grep { $_ ne 'succeeded' } values %seen;
                    push @errors,"join: $case" if !!($kind eq 'join') != !!$complete;
                    if ($kind eq 'dispatch') {
                        my $id = $op->{item}{instance};
                        push @errors,"dispatch: $case" if $seen{$id} ne 'pending' || keys(%busy) >= $limit
                            || ($occupied && $id eq $left)
                            || ($id eq $compare && ($first ne 'succeeded' || $second ne 'succeeded'));
                    } elsif ($kind eq 'cancel') {
                        push @errors,"cancel: $case" unless $op->{item}{instance} eq $compare && $third eq 'pending'
                            && ($first eq 'cancelled' || $second eq 'cancelled');
                    } elsif ($kind eq 'failed') {
                        push @errors,"failed: $case" if keys(%busy) || !@{$op->{children}};
                    }
                }
            }
        }
    }
}
is_deeply(\@errors,[],"dispatch, join and cancellation invariants across $checked snapshots");

# A language comprehension experiment using the actual parent-visit and child
# receipts. Deterministic observations stand in for two model responses.
my $cli = "$FindBin::Bin/../bin/servitor";
my $root = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = "$root/state";
END { chdir '/' }
chdir $root or die $!;
sub rows {
    open my $fh,'-|',$cli,'workflow',@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "workflow @_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }
sub define {
    my ($id,$states,$edges) = @_;
    open my $fh,'>',"$id.json" or die $!;
    print {$fh} encode_json({initial=>$states->[0],states=>$states,terminal=>[$states->[-1]],transitions=>$edges});
    close $fh or die $!;
    one(qw(definition publish --expected 0 --id),$id,'--file',"$id.json");
}
define('study',[qw(collect complete)],[
    {from=>'collect',name=>'summarize',to=>'complete',requires=>['children']}]);
define('reading',[qw(ready reading reported)],[
    {from=>'ready',name=>'read',to=>'reading',requires=>['inputs']},
    {from=>'reading',name=>'report',to=>'reported',requires=>['observation']}]);
open my $input,'>','trial' or die $!;
print {$input} encode_json({operation_id=>'compose',objective=>'Read'});
close $input;
open my $auth_pipe,'-|',$cli,qw(authorization create --file trial) or die $!;
my $shadow=decode_json(scalar <$auth_pipe>)->{authorization_id};
close $auth_pipe or die;
my @parent=qw(instance start --id round --definition study --revision 1);
one(@parent,'--shadow-authorization-id',$shadow);
ok(system($cli,'workflow',@parent)!=0,'replay cannot remove attribution');
sub children { return map { $_->{child}=>$_ } rows(qw(child list --id round --expected 0)) }
for my $expected ($left,$right,$compare) {
    my %existing = children();
    my $op = WorkflowComposition::materialize($items,\%existing);
    is($op->{item}{instance},$expected,'restart selects first missing reading');
    my @create = (qw(child start --id round --expected 0 --definition reading --revision 1 --until reported --child),
        $expected,'--ref','dependencies='.encode_json($op->{dependencies}));
    my $receipt = one(@create);
    is(one(qw(instance show --id),$expected)->{shadow_authorization_id},$shadow,'child inherits parent attribution');
    is_deeply(one(@create),$receipt,'lost child receipt replays exactly');
}
my %existing = children();
is(WorkflowComposition::materialize($items,\%existing)->{kind},'activate','all readings materialized');
sub step {
    my %rows = children();
    my %observed = map { $_=>($rows{$_}{satisfied} ? 'succeeded' : $rows{$_}{terminal} ? 'failed'
        : $rows{$_}{state} eq 'ready' ? 'pending' : 'active') } keys %rows;
    my %busy = map { $_=>1 } grep { $observed{$_} eq 'active' } keys %rows;
    return WorkflowComposition::decide($items,\%observed,{workers=>\%busy,owners=>{}},2);
}
sub dispatch {
    my $op = step();
    is($op->{kind},'dispatch','dispatch an eligible reading');
    my %rows = children();
    my @inputs = map { $rows{$_}{refs}{observation} } @{$op->{inputs}};
    my $id = $op->{item}{instance};
    one(qw(transition apply --expected 0 --name read --id),$id,'--operation-id',"read-$id",'--ref','inputs='.encode_json(\@inputs));
    return \@inputs;
}
sub report {
    my ($id,$observation) = @_;
    one(qw(transition apply --expected 1 --name report --id),$id,'--operation-id',"report-$id",'--ref',"observation=$observation");
}
dispatch();
dispatch();
report($right,'conditional');
is(step()->{kind},'wait','comparison needs both observations');
report($left,'guard');
is_deeply(dispatch(),[qw(conditional guard)],'input order follows requires, independently of join order');
report($compare,'different interpretations');
my $join = step();
is_deeply($join,{kind=>'join',children=>[$left,$right,$compare]},'exact plan membership in deterministic order');
my @join = (qw(child join --id round --expected 0 --name summarize --operation-id finish),
    map { ('--child',$_) } @{$join->{children}});
my $receipt = one(@join);
is_deeply(one(@join),$receipt,'aggregate replays on the same visit');
is(decode_json($receipt->{refs}{children})->{$compare}{refs}{observation},'different interpretations',
    'joined result carries the comparative observation');
done_testing();
