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
use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{SERVITOR_CLI} = $cli;
sub project {
    my ($name) = @_;
    mkdir "$dir/$name" or die $!;
    chdir "$dir/$name" or die $!;

    for my $file (qw(Project.pm setup format observe edit)) {
        copy("$FindBin::Bin/../docs/workflow-examples/improvement/$file",$file) or die $!;
        chmod 0700,$file or die $!;
    }
    system($^X,'setup') == 0 or die "setup failed";
    save_bytes('allow-preview-edit','');
}

sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

sub registry { decode_json(read_bytes('.servitor/workflows.json')) }
sub artifact { api(qw(executor get),$_[0]) }

my $path = '.servitor/workflows.json';
sub submit {
    save_bytes('brief',encode_json({id=>$_[0],title=>'Format',brief=>($_[1] // '"alpha"')}));
    one(qw(project brief --file brief));
}
sub advance {
    my ($condition) = @_;
    my $end = time+55;
    while (time < $end) {
        my $r = one('step');
        return $r if $condition->($r);
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        sleep .05 if $r->{status};
    }
    die 'timeout waiting for workflow';
}
sub history {
    my @subscriptions = rows(qw(project subscriptions));
    return api(qw(executor trace),$subscriptions[-1]{instance})->{history};
}
sub judgments {
    my ($history) = @_;
    my $a = artifact($history->[1]{refs}{economy});
    my $b = artifact($history->[2]{refs}{coverage});
    is($a->{trial},$b->{trial},'shared evidence');
    is($a->{choice},'selective','savings recommendation preserved');
    is($b->{choice},'full','coverage recommendation preserved');
    return [$a,$b];
}
sub independent {
    submit('independent');
    advance(sub { one(qw(workflow instance show --id independent))->{terminal} });
    is(one(qw(workflow instance show --id independent))->{outcome},'succeeded','independent work completed');
}
for my $case (qw(stale revoked)) {
    subtest $case => sub {
        project($case);
        submit('original');
        advance(sub { ($_[0]{event}//'') eq 'effect_apply_intent' });
        my $before = judgments(history());
        if ($case eq 'stale') {
            save_bytes($path,encode_json({%{registry()},priority=>'unranked'}));
        } else {
            unlink 'allow-preview-edit' or die $!;
        }
        my $expected = read_bytes($path);
        my $result = one('step');
        is($result->{event},'blocked','precondition conflict before write');
        like($result->{detail},$case eq 'stale' ? qr/registry changed/ : qr/preview grant missing/,'specific reason');
        is_deeply(judgments(history()),$before,'both recommendations survive conflict');
        independent();
        is(read_bytes($path),$expected,'selection untouched');
        ok(!-e 'applications','no write attempt');
        is(scalar rows(qw(workflow decision list)),0,'no preference question');
    };
}
subtest 'unranked objectives' => sub {
    project('unranked');
    save_bytes($path,encode_json({%{registry()},priority=>'unranked'}));
    submit('original');
    advance(sub { ($_[0]{event}//'') eq 'decision_requested' });
    judgments(history());
    my $q = one(qw(workflow decision list --open));
    my $subject = $q->{request}{subject};
    is(artifact($subject)->{economy},'selective','subject binds measured alternatives');
    independent();
    ok(!-e 'applications','silence authorizes no edit');
    save_bytes('answer',encode_json({subject=>$subject,expected=>$q->{visit},choice=>'coverage',
        operation_id=>'prefer-validation'}));
    one(qw(workflow decision respond --id),$q->{id},qw(--file answer));
    advance(sub { ($_[0]{status}//'') eq 'idle' && !grep { !$_->{terminal} } rows(qw(workflow instance list)) });
    my @receipts = rows(qw(project subscriptions));
    is(scalar @receipts,2,'new workload reconsidered');
    for my $receipt (@receipts) {
        my $last = api(qw(executor trace),$receipt->{instance})->{history}[-1];
        is($last->{name},'retain','operator prioritizes verification');
        is(artifact($last->{refs}{candidate})->{answer},$q->{id},'same answer cited');
    }
    is(scalar rows(qw(workflow decision list)),1,'only the unresolved preference asked');
    ok(!-e 'applications','no selection applied');

    submit('expanded','"beta"');
    advance(sub { ($_[0]{event}//'') eq 'decision_requested' });
    my $new = one(qw(workflow decision list --open));
    isnt($new->{request}{subject},$subject,'new evidence falls outside the first answer');
    unlink 'allow-preview-edit' or die $!;
    save_bytes('answer',encode_json({subject=>$new->{request}{subject},expected=>$new->{visit},
        choice=>'economy',operation_id=>'prefer-savings'}));
    one(qw(workflow decision respond --id),$new->{id},qw(--file answer));
    my $blocked = advance(sub { ($_[0]{event}//'') eq 'blocked' });
    like($blocked->{detail},qr/preview grant missing/,'an explicit preference supplies no edit authority');
    my $decision = artifact(history()->[-1]{refs}{candidate});
    is($decision->{answer},$new->{id},'updated preference applied to the new comparison');
    is($decision->{next},'selective','recommendation changed');
    is(registry()->{entry_points}{brief},'full','revocation wins');
    ok(!-e 'applications','no writes after withdrawal');
};
done_testing;
