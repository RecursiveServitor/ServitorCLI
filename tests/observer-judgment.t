#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
make_path('.servitor/workflows');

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

# Two ordinary executors inspect the same successful run. Only the project
# knows what the cost units, incident records and recommendations mean.
my %registry;
for my $observer (qw(speed attention)) {
    put($observer,<<'EXEC');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $r = decode_json(<STDIN>);
my $ref = $r->{refs}{basis};
open my $pipe,'-|',$ENV{SERVITOR_CLI},qw(project snapshot --ref),$ref or die $!;
my $snapshot = decode_json(<$pipe>);
close $pipe or die $!;
my @samples = map { decode_json($_->[4]) }
    grep { $_->[0] eq 'result' && $_->[3] eq 'measurement' } @{$snapshot->{facts}};
die 'missing comparison' unless @samples;
my ($saving,$failures,$questions) = (0,0,0);
for my $sample (@samples) {
    $saving += $sample->{baseline} - $sample->{alternative};
    $failures += $sample->{failures};
    $questions += $sample->{questions};
}
my $cost = $0 =~ m{/speed$} ? $failures + $questions : 10*$failures + 20*$questions;
my $choice = $saving > $cost ? 'try' : 'retain';
open my $log,'>>','invocations' or die $!;
print {$log} "$r->{instance}\n";
close $log or die $!;
print encode_json({outcome=>'report',refs=>{choice=>$choice,basis=>$ref,
    reason=>"saved $saving, failures $failures, questions $questions"}});
EXEC
    chmod 0700,$observer or die $!;
    my $file = ".servitor/workflows/$observer.json";
    $registry{$observer} = $file;
    put($file,encode_json({
        version=>1,id=>$observer,
        definition=>{initial=>'inspect',states=>[qw(inspect filed)],terminal=>['filed'],
            terminal_outcomes=>{filed=>'observed'},
            transitions=>[{name=>'record',from=>'inspect',to=>'filed',requires=>[qw(choice reason basis)]}]},
        policy=>{states=>{inspect=>{executor=>$observer,outcomes=>{report=>'record'}}}},
        subscriptions=>[{id=>'quiet',event=>'project.quiescent',version=>1,inputs=>{basis=>'snapshot'}}],
    }));
}
put('.servitor/workflows.json',encode_json({version=>1,workflows=>\%registry}));
put('definition',encode_json({initial=>'run',states=>[qw(run shipped)],terminal=>['shipped'],
    terminal_outcomes=>{shipped=>'succeeded'},
    transitions=>[{from=>'run',to=>'shipped',name=>'finish',requires=>['measurement']}]}));
one(qw(workflow definition publish --id experiment --expected 0 --file definition));
sub sample {
    my ($id,$seconds)=@_;
    one(qw(workflow instance start --definition experiment --revision 1 --id),$id);
    my $measurement = encode_json({baseline=>$seconds,alternative=>5,failures=>2,questions=>1});
    one(qw(workflow transition apply --expected 0 --name finish --id),$id,
        '--operation-id',"finish-$id",'--ref',"measurement=$measurement");
    is(one(qw(workflow instance show --id),$id)->{outcome},'succeeded','ordinary successful run');
}
sub settle {
    my $end = time+45;
    while (time < $end) {
        my $r=one('step');
        die $r->{detail} if ($r->{event}//'') eq 'blocked';
        last if ($r->{status}//'') eq 'idle' && !grep { !$_->{terminal} } rows(qw(workflow instance list));
        sleep .04 if $r->{status};
    }
    is(one('step')->{status},'idle','observer results do not trigger another offer');
    return rows(qw(project subscriptions));
}
sub compare {
    my ($pair,$attention,$saving) = @_;
    my %reports;
    for my $receipt (@$pair) {
        my $trace = one(qw(executor trace),$receipt->{instance});
        is($trace->{instance}{outcome},'observed','pinned observer disposition');
        my $refs = $trace->{history}[0]{refs};
        is($refs->{basis},$receipt->{snapshot},'report cites assigned snapshot');
        $reports{$receipt->{selection}} = $refs;
    }
    is($reports{speed}{basis},$reports{attention}{basis},'same immutable evidence');
    is($reports{speed}{reason},$reports{attention}{reason},'same measured facts');
    like($reports{speed}{reason},qr/^saved $saving,/, 'includes all available measurements');
    is($reports{speed}{choice},'try','cost-sensitive observer sees opportunity');
    is($reports{attention}{choice},$attention,'other observer gives interruptions more weight');
}
sample('first',20);
my @first=settle();
is(scalar @first,2,'two independent subscribers');
compare(\@first,'retain',15);
sample('second',100);
my @all=settle();
is(scalar @all,4,'each observer reconsidered once');
isnt($all[2]{snapshot},$first[0]{snapshot},'new material reopens consideration');
compare([@all[2,3]],'try',110);
is_deeply([@all[0,1]],\@first,'previous judgments retain their receipts');
open my $log,'<','invocations' or die $!;
chomp(my @runs=<$log>);
is_deeply([sort @runs],[sort map { $_->{instance} } @all],'one launch per observer per snapshot');
is(scalar rows(qw(project followups)),0,'advice grants no automatic follow-up');
done_testing();
