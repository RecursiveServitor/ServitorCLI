package RouteProject;
use strict;
use warnings;
use Cwd qw(abs_path);
use FindBin;
use File::Copy qw(copy);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;
use lib "$FindBin::Bin/../docs/workflow-examples/routes";
use Search;
use Exporter 'import';
our @EXPORT = qw(install_routes rows artifact journey);

use JSON::PP;
use Test::More;

use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
sub install_routes {
    $ENV{SERVITOR_CLI} = $cli;
    my $examples = "$FindBin::Bin/../docs/workflow-examples";
    copy("$examples/improvement/Project.pm",'Project.pm') or die $!;
    for my $file (qw(Search.pm setup routes network.json)) {
        copy("$examples/routes/$file",$file) or die $!;
        chmod 0700,$file or die $!;
    }
    system($^X,'setup') == 0 or die "setup failed";
}

sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

sub artifact { api(qw(executor get),$_[0]) }
my $round = 0;
sub journey {
    my ($id,$origin,$advice) = @_;
    my $input = {origin=>$origin};
    $input->{advice} = $advice if defined $advice;
    save_bytes('brief',encode_json({id=>$id,title=>'Find a route',brief=>encode_json($input)}));
    one(qw(project brief --file brief));
    my $end = time+45;
    while (time < $end) {
        my $r = one('step');
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        last if ($r->{status}//'') eq 'idle' && !grep { !$_->{terminal} } rows(qw(workflow instance list));
        sleep .04 if $r->{status};
    }
    is(one('step')->{status},'idle',"$id settles");
    my @subscriptions = rows(qw(project subscriptions));
    is(scalar @subscriptions,++$round,'one survey per journey');
    my $trace = api(qw(executor trace),$id);
    is($trace->{instance}{outcome},'arrived','custom journey outcome');
    my $ref = $trace->{history}[0]{refs}{trip};
    my $trip = artifact($ref);
    ok(verify(artifact($trip->{map}),$origin,$trip->{route}),'stored route valid on its own map');
    my $survey = api(qw(executor trace),$subscriptions[-1]{instance});
    is($survey->{instance}{outcome},'recorded','custom survey outcome');
    my $result = $survey->{history}[0]{refs}{advice};
    my $report = artifact($result);
    is($report->{snapshot},$subscriptions[-1]{snapshot},'survey cites assigned snapshot');
    is($report->{sources}{$id},$ref,'survey links to real trip');
    return ($trip,$report,$result);
}
1;
