#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use ProjectScope ();
use ProviderAdapter ();
use Runs ();
use Test::More;
use WorkflowCheck ();
use Workspace ();

my $root = abs_path("$FindBin::Bin/..");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local %ENV = (HOME=>$dir,PATH=>'/usr/bin:/bin',XDG_STATE_HOME=>"$dir/state");
my $outer = "$dir/outer checkout";
my $nested = "$outer/placeholder";
my $child = "$nested/child";
make_path("$nested/.git",$child);
sub marker {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1] or die $!;
    close $fh or die $!;
}
sub roots {
    my ($expected,$why) = @_;
    is(Runs::project(),$expected,"controller $why");
    is(ProviderAdapter::project_root(),$expected,"provider $why");
    my ($status,$out,$err) = WorkflowCheck::command('',"$root/lib/provider-adapters",'--project-root');
    is($status,0,'scheduler lookup') or diag $err;
    is($out,"$expected\0","scheduler $why");
}
sub workspace {
    my ($base,$allowed) = @_;
    local $ENV{XDG_CONFIG_HOME} = "$base/config";
    my $ok = eval { Workspace::enter('lab',1); 1 };
    if ($allowed) { ok($ok,'private Workspace allowed under a placeholder') or diag $@ }
    else { like($@,qr/outside Git checkouts/,'real checkout protects nested Workspace') }
    chdir $child or die $!;
}
chdir $child or die $!;
marker("$nested/.git/HEAD","ref: refs/heads/main\n");
roots($child,'ignores a HEAD with no repository');
is(ProjectScope::key(),"dir:$child",'placeholder cannot change the directory scope');
workspace($nested,1);
unlink "$nested/.git/HEAD" or die $!;
rmdir "$nested/.git" or die $!;
marker("$nested/.git","gitdir: ../missing\n");
roots($child,'ignores broken Git link');
workspace($nested,1);
system('git','init','-q','-b','main',$outer) == 0 or die;
roots($outer,'sees enclosing unborn branch through a broken link');
is(ProjectScope::key(),"git:$outer/.git",'common directory of outer checkout');
workspace($nested,0);
unlink "$nested/.git" or die $!;
mkdir "$nested/.git" or die $!;
marker("$nested/.git/HEAD","ref: refs/heads/main\n");
roots($outer,'rejects false positive from parent discovery');
workspace($nested,0);
chdir $nested or die $!;
eval { ProjectScope::key() };
like($@,qr/Cannot resolve Git project/,'damaged local marker cannot silently adopt outer scope');
chdir $outer or die $!;
system(qw(git -c user.name=test -c user.email=test@example.org commit -qm base --allow-empty)) == 0 or die;
my $linked = "$dir/linked checkout";
system('git','worktree','add','-q','--detach',$linked) == 0 or die;
make_path("$linked/nested");
chdir "$linked/nested" or die $!;
{
    local $ENV{GIT_DIR} = "$dir/absent";
    local $ENV{GIT_WORK_TREE} = $dir;
    local $ENV{GIT_OBJECT_DIRECTORY} = "$dir/no-objects";
    local $ENV{GIT_COMMON_DIR} = "$dir/not-common";
    roots($linked,'uses real linked checkout despite caller Git environment');
    is(ProjectScope::key(),"git:$outer/.git",'linked checkout shares its actual common directory');
    is($ENV{GIT_COMMON_DIR},"$dir/not-common",'Git paths restored to caller');
    workspace($linked,0);
}
{
    local $ENV{SERVITOR_PROVIDER_WORKSPACE} = $outer;
    local $ENV{SERVITOR_PROVIDER_PROJECT} = "$dir/owner";
    is(ProviderAdapter::project_root(),"$dir/owner",'provider redirection follows verified discovery');
}
done_testing;
