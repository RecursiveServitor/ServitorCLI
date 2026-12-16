#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP qw(decode_json);
use POSIX ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
chdir $tmp or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
$ENV{PATH} = "$tmp:$FindBin::Bin/../bin:/usr/bin:/bin";
$ENV{TMPDIR} = $ENV{FIXTURE} = $tmp;
$ENV{XDG_STATE_HOME} = "$tmp/state";
my $db = "$tmp/state/servitor/runs.sqlite3";
my $main = "$tmp/owner's repo";
my $link = "$tmp/linked";
my $other = "$tmp/clone";
my $missing = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

sub invoke {
    my ($expected,@args) = @_;
    my $pid = open my $pipe, '-|';
    die $! unless defined $pid;
    unless ($pid) {
        POSIX::close(0);
        open STDERR, '>', "$tmp/errors" or die $!;
        exec $cli,@args or POSIX::_exit(127);
    }
    my @lines = <$pipe>;
    close $pipe;
    is($?, $expected << 8, "@args exits $expected") or do {
        open my $log,'<',"$tmp/errors" or die $!;
        diag(<$log>);
    };
    return @lines;
}
sub rows { [map {decode_json($_)} invoke(0,'run',@_)] }
sub launches { rows('list',@_) }
sub submit {
    my ($mode) = @_;
    local $ENV{MODE} = $mode;
    # Deliberately discard the scheduler receipt.
    invoke(0, 'schedule','--json','--provider','scripted','--prompt','private task');
}
sub command { system(@_) == 0 or die "@_ failed" }
sub script {
    my ($name,$content) = @_;
    open my $out,'>',$name or die $!;
    print {$out} $content;
    close $out or die $!;
    chmod 0755, $name or die $!;
}
is_deeply(launches('--json'), [], 'empty state with closed stdin');
ok(!-e $db,'first read creates no database');
for my $sub (qw(list show sessions progress)) {
    like(join('',invoke(0,'run',$sub,'--help')),qr/Usage: servitor run/,"$sub help");
}
is_deeply([invoke(2,qw(run list --parent invalid))],[],'bad parent leaves stdout empty');
is_deeply([invoke(2,qw(run progress),$missing,'bad')],[],'validate before opening the database');
is_deeply([invoke(44,qw(run show),$missing)],[],'missing launch leaves stdout empty');

script('at', <<'SH');
#!/bin/sh
set -eu
case "$MODE" in
    queued) cat >/dev/null ;;
    lost)
        cat >/dev/null
        # The recorded process exits before publishing an exit status.
        SERVITOR_CALLER_PROMPT="$FIXTURE/prompt" "$SERVITOR_RECORDER" starting scripted '' 0 "$$" ;;
    inline) sh ;;
esac
echo 'job 1 at now' >&2
SH
command('git','init','-q',$main);
chdir $main or die $!;
command('mkdir','-p','.servitor/providers');
script('.servitor/providers/scripted', <<'SH');
#!/bin/bash
set -euo pipefail
cat >/dev/null
if [[ $SERVITOR_GENERATION == 0 ]]; then
    cd "$FIXTURE/clone"
    servitor job --command /bin/sh --arg -c --arg 'echo command; exit 7' |
        servitor schedule --provider scripted --continue --json >/dev/null
    servitor job --command /bin/true |
        MODE=lost servitor schedule --provider scripted --continue --json >/dev/null
else
    MODE=queued servitor schedule --json --provider scripted --prompt grandchild >/dev/null
fi
SH
command('git','add','-f','.servitor/providers/scripted');
command('git','-c','user.name=Test','-c','user.email=test@example.test','commit','-qm','fixture');
command('git','worktree','add','-q','--detach',$link);
command('git','clone','-q',$main,$other);

submit('inline');
my $active = launches();
is_deeply([map {$_->{state}} @$active],[qw(queued starting)],'only unfinished launches, in submission order');
my ($grandchild,$lost) = @$active;
ok($lost->{runner_lost} && $lost->{job_id},'lost runner remains discoverable');
my $root = $lost->{root_id};
is($lost->{parent_id},$root,'recover parent without saving an ID');
is($grandchild->{root_id},$root,'grandchild retains its original project');
is_deeply(launches('--parent',$root),[$lost],'parent selects direct outstanding children only');
my $children = launches('--parent',$root,'--all');
is(scalar @$children,2,'include finished direct child');
my $done = $children->[0];
is($done->{run_id},$grandchild->{parent_id},'completed parent is still addressable');
is($done->{state},'finished','continuation finished');
is_deeply(launches('--parent',$done->{run_id}),[$grandchild],'follow a second level');
my $show = rows('show',$done->{run_id})->[0];
is($show->{job}{id},$done->{job_id},'command identity recovered');
is($show->{job}{exit_status},7,'failed command result survives');
ok(-s $show->{job}{evidence},'command output available');
my $attempts = rows('sessions',$done->{run_id});
is(scalar @$attempts,1,'one provider entry');
is($attempts->[0]{exit_status},0,'provider status independent of command exit');
is(rows('show',$lost->{run_id})->[0]{job}{state},'unavailable','missing command result stays unknown');
is_deeply(rows('sessions',$lost->{run_id}),[],'no invented attempt');
my $all = launches('--all');
is($all->[0]{generation},0,'machine root defaults to generation zero');
ok(!defined $all->[0]{parent_id} && $all->[0]{run_id} eq $root,'root has no parent');
ok(!grep({ exists $_->{detail} || exists $_->{identity} } @$all),'summary omits command details and process identity');

chdir $other or die $!;
is_deeply(launches('--all'),[],'child working directory cannot claim the tree');
is_deeply(launches('--all','--parent',$root),[],'parent filter cannot cross project scope');
submit('queued');
chdir $link or die $!;
is_deeply(launches('--all'),$all,'linked worktree shares history, unrelated clone excluded');
command('sqlite3',$db,'DROP TABLE run_root_projects');
is_deeply(launches('--all'),$all,'legacy path-only database visible from linked checkout');
submit('queued');
chdir $main or die $!;
my $mixed = launches('--all');
is(scalar @$mixed,5,'legacy and newly scoped launches coexist');
command('git','worktree','remove',$link);
is_deeply(launches('--all'),$mixed,'removed worktree leaves root discoverable');
command('git','clone','-q',$main,$link);
chdir $link or die $!;
is_deeply(launches('--all'),[],'reused checkout path cannot take a scoped launch');
{
    local $ENV{SERVITOR_CONTROL_PROJECT} = "git:$main/.git";
    submit('queued');
}
is_deeply(launches('--all'),[],'private checkout does not own controller launch');
chdir $main or die $!;
is(scalar @{launches('--all')},6,'controller scope survives separate checkout');
is_deeply(launches('--parent',$missing),[],'unknown parent is an empty query');
chdir $tmp or die $!;
command('mkdir','plain','plain/nested');
chdir 'plain' or die $!;
command('cp','-r',"$main/.servitor",'.');
submit('queued');
is(scalar @{launches()},1,'non-Git launch belongs to its submission directory');
chdir 'nested' or die $!;
is_deeply(launches('--all'),[],'another directory outside Git has its own scope');
chdir $tmp or die $!;
done_testing();
