#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;

sub put {
    open my $fh,'>:raw',$_[0] or die $!;
    print {$fh} $_[1] or die $!;
    close $fh or die $!;
}
sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

my $definition = {initial=>'working',states=>[qw(working sealed done)],terminal=>[qw(sealed done)],
    transitions=>[{name=>'finish',from=>'working',to=>'sealed',requires=>[]}]};
sub publish {
    my ($expected,$body) = @_;
    put('flow',encode_json($body));
    return one(qw(workflow definition publish --id batch --file flow --expected),$expected);
}
sub start {
    my ($id,$rev)=@_;
    one(qw(workflow instance start --definition batch --id),$id,'--revision',$rev);
}
sub finish {
    one(qw(workflow transition apply --name finish --expected 0 --id),$_[0],'--operation-id',"finish-$_[0]");
}
sub graph_status {
    one(qw(telos graph --node),"workflow:$_[0]")->{workflow_status};
}

publish(0,$definition);
start('old',1);
finish('old');
my $db = "$dir/state/servitor/workflow.sqlite3";
sub sqlite {
    open my $f,'-|','sqlite3',$db,$_[0] or die $!;
    my $value=<$f>;
    close $f or die "sqlite failed";
    return $value;
}
# Recreate the previous schema around a real instance and recorded transition.
sqlite('DROP TABLE terminal_outcomes; PRAGMA user_version=7;');
my ($old) = grep { $_->{key} eq 'workflow:old' } @{one(qw(telos graph))->{nodes}};
is($old->{workflow_status}{outcome},'unknown','graph overview works before migration');
is(sqlite('PRAGMA user_version;'),"7\n",'overview does not migrate state');
is(one(qw(workflow instance show --id old))->{outcome},'unknown','CLI preserves the original outcome');
is(sqlite('PRAGMA user_version;'),"11\n",'existing workflow database upgraded');
for my $invalid ({working=>'succeeded'},{missing=>'failed'},{sealed=>[]},[]) {
    put('invalid',encode_json({%$definition,terminal_outcomes=>$invalid}));
    isnt(system($cli,qw(workflow definition publish --id batch --file invalid --expected 1)),0,
        'only terminal states can map to named outcomes');
}
my $declared={sealed=>'succeeded',done=>'blocked'};
is_deeply(publish(1,{%$definition,terminal_outcomes=>$declared})->{terminal_outcomes},$declared,
    'declarations round-trip with the revision');
start('parent',2);
one(qw(workflow child start --id parent --expected 0 --definition batch --revision 2 --child checked --until sealed --require proof=accepted));
finish('checked');
is(one(qw(workflow child list --id parent))->{disposition},'failed','status does not supply missing proof');
isnt(system($cli,qw(workflow child join --id parent --expected 0 --child checked --operation-id bad --name finish)),0,
    'a succeeded label cannot authorize a join');
is(one(qw(workflow instance show --id parent))->{state},'working','parent stays on its actual visit');
publish(2,{%$definition,terminal_outcomes=>{sealed=>'archived_for_review'}});
start('new',3);
finish('new');
my %visits=map { $_->{id}=>$_ } rows(qw(workflow instance list));
for my $pair ([old=>'unknown'],[checked=>'succeeded'],[new=>'archived_for_review']) {
    my ($id,$outcome)=@$pair;
    is($visits{$id}{outcome},$outcome,"$id retains pinned outcome");
    is(graph_status($id)->{outcome},$outcome,"$id graph agrees");
    my $trace=one(qw(executor trace),$id);
    is($trace->{instance}{outcome},$outcome,"$id executor sees the same result");
    is($trace->{definition}{terminal_outcomes}{sealed}//'unknown',$outcome,"$id declaration stays pinned");
}
ok(!exists $visits{parent}{outcome},'active visit has no terminal outcome');
done_testing();
