#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use FindBin;
use File::Copy qw(copy);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;
use File::Temp qw(tempdir);

use JSON::PP;
use Test::More;
use lib $FindBin::Bin;
use ObservationProbe;
use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
local $ENV{SERVITOR_CLI} = $cli;
for my $file (qw(Project.pm setup format observe edit)) {
    copy("$FindBin::Bin/../docs/workflow-examples/improvement/$file",$file) or die $!;
    chmod 0700,$file or die $!;
}
system($^X,'setup') == 0 or die "setup failed";
ObservationProbe::install(qw(learn compare));
save_bytes('allow-preview-edit','');

sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

sub registry { decode_json(read_bytes('.servitor/workflows.json')) }
sub artifact { api(qw(executor get),$_[0]) }
sub interrupt_edit {
    my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
    mkdir "$dir/cut" or die $!;
    symlink "$FindBin::Bin/servitor-test-sqlite","$dir/cut/sqlite3" or die $!;
    local $ENV{PATH}="$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'effect_receipt',"$dir/killed");
    system($cli,'step');
    ok(-f 'killed','interrupted before recording effect receipt');
    is(registry()->{entry_points}{brief},'selective','selection already changed');
}
my @edits;
my $round = 0;
sub exercise {
    my ($id,$input,$method,$calls,$title,$next) = @_;
    ++$round;
    my $selection = registry()->{receipt} // 'initial';
    save_bytes('brief',encode_json({id=>$id,title=>'Format',brief=>$input}));
    one(qw(project brief --file brief));
    my $end = time+90;
    while (time < $end) {
        my $r = one('step');
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        interrupt_edit() if $round == 1 && ($r->{event}//'') eq 'effect_apply_intent';
        last if ($r->{status}//'') eq 'idle' && !grep { !$_->{terminal} } rows(qw(workflow instance list));
        sleep .04 if $r->{status};
    }
    is(one('step')->{status},'idle',"$id settles");
    my @subscriptions = rows(qw(project subscriptions));
    is(scalar @subscriptions,$round,'one observation per workload');
    my $trace = api(qw(executor trace),$subscriptions[-1]{instance});
    is($trace->{instance}{outcome},'observed','observer finished');
    my $history = $trace->{history};
    is(api(qw(executor trace),$id)->{instance}{outcome},'succeeded','formatter completed');
    my $candidate = $history->[3]{refs}{candidate};
    my $decision = artifact($candidate);
    my $trial = artifact($decision->{trial});
    is($trial->{snapshot},$subscriptions[-1]{snapshot},'judgment cites assigned snapshot');
    is(scalar @{$trial->{runs}},$round,'all prior measurements accessible');
    if ($id eq 'restored') {
        my ($failed) = grep { $_->{instance} eq 'unseen' } @{$trial->{runs}};
        ok($failed && !$failed->{matches},'restoration preserves evidence of the bad result');
    }
    my ($run) = grep { $_->{instance} eq $id } @{$trial->{runs}};
    my $record = artifact($run->{measurement});
    is($record->{method},$method,"$id ran $method");
    is_deeply($record->{selection},$selection,'measurement links to selection');
    is($run->{calls},$calls,'actual checker calls');
    open my $pipe,'-|',$cli,qw(executor get),$record->{output} or die $!;
    my $bytes = do { local $/; <$pipe> };
    close $pipe or die "missing output";
    is(length($bytes),$record->{bytes},'original artifact size preserved');
    is(decode_json($bytes)->{title},$title,'observed title');
    is($decision->{next},$next,'project choice');
    is(registry()->{entry_points}{brief},$next,'future selection');
    if ($method ne $next) {
        my $operation = $history->[-1]{refs}{release};
        is_deeply(registry()->{receipt},{decision=>$candidate,operation=>$operation},'edit cites recommendation');
        push @edits,$operation;
    } else {
        is($history->[-1]{name},'retain','no effect on retention');
        is_deeply(registry()->{receipt},$selection,'selection untouched');
    }
    return $decision;
}
my $first = exercise('baseline','"alpha"','full',2,'alpha','selective');
ok(-f 'killed','recovered interrupted selection');
my $economy = artifact($first->{economy});
my $coverage = artifact($first->{coverage});
is($economy->{trial},$coverage->{trial},'same evidence');
is_deeply($economy->{calls},{full=>4,skip=>2,selective=>3},'trial checks counted separately');
is_deeply($economy->{mismatches},{skip=>1},'cheapest shortcut damages a title');
is($economy->{choice},'selective','economy rejects shortcut');
is($coverage->{choice},'full','coverage disagrees');
exercise('repeat','"alpha"','selective',1,'alpha','selective');
my $bad = exercise('unseen','"a\u2003b"','selective',1,'ab','full');
like($bad->{reason},qr/output loss/,'project detects regression after successful execution');
save_bytes('lose-pointer','');
exercise('restored','"a\u2003b"','full',2,"a\x{2003}b",'full');
is_deeply([split /\n/,read_bytes('applications')],\@edits,'only adoption and restoration applied');
is(scalar rows(qw(workflow decision list --open)),0,'no open operator questions');
ObservationProbe::check('formatter',[6,0,3,0],[6,6,9,9]);
done_testing;
