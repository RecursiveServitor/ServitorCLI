#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use GitSnapshot ();
use GitWorkspace qw(git);
use ProjectDeliverable ();
use Test::More;

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local %ENV = (HOME=>$dir,PATH=>'/usr/bin:/bin',GIT_CONFIG_NOSYSTEM=>1);
chdir $dir or die $!;
sub put {
    my ($path,$bytes) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $bytes or die $!;
    close $fh or die $!;
}
sub bytes {
    open my $fh,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fh>;
}

for my $format (qw(sha1 sha256)) {
    my $root = "$dir/$format";
    git('init','-q','-b','main',"--object-format=$format",$root);
    chdir $root or die $!;
    git(qw(config user.name Tester));
    git(qw(config user.email tester@example.invalid));
    mkdir 'nested' or die $!;
    my $binary = ("\x00\xff\n" x 50000)."\x00";
    put("nested/a b\n.bin",$binary);
    put('tool',"#!/bin/sh\necho hello\n");
    chmod 0700,'tool' or die $!;
    put('empty','');
    put('template','Last revision $Format:%H$');
    put('.gitattributes',"*.bin export-ignore\ntemplate export-subst\n");
    git(qw(add .));
    git(qw(commit -qm verified));
    my $oid = git(qw(rev-parse HEAD));
    put('tool',"unverified\n");
    git(qw(commit -qam advanced));
    git('replace',$oid,'HEAD');
    my $refs = git(qw(show-ref));
    for my $mode (qw(export checkout)) {
        my $checkout = $mode eq 'checkout';
        my $dest = "$dir/$format $mode";
        is(GitSnapshot::write_tree("$root/.git",$oid,$dest,$checkout),5,"$format $mode file count");
        is(bytes("$dest/nested/a b\n.bin"),$binary,'binary data and path survive archive attributes');
        is(bytes("$dest/template"),'Last revision $Format:%H$','no substitution');
        is(-s "$dest/empty",0,'zero-byte file');
        ok(-x "$dest/tool" && !-x "$dest/template",'executable flag');
        is(bytes("$dest/tool"),"#!/bin/sh\necho hello\n",'replacement object and working tree ignored');
        if ($checkout) {
            is(git('-C',$dest,qw(rev-parse HEAD)),$oid,'original commit');
            is(git('-C',$dest,qw(status --porcelain)),'','index matches files');
            ok(!-e "$dest/.git/objects/info/alternates",'independent object store');
        } else {
            ok(!-e "$dest/.git",'export excludes repository');
        }
    }
    is(git(qw(show-ref)),$refs,'source refs untouched');
    symlink '../outside','link' or die $!;
    git(qw(add link));
    git(qw(commit -qm symlink));
    eval { GitSnapshot::write_tree("$root/.git",git(qw(rev-parse HEAD)),"$dir/link-$format",0) };
    like($@,qr/Symlinks and submodules/,'reject symlink before copying files');
    ok(!-e "$dir/link-$format/tool" && !-l "$dir/link-$format/link",'no partial files');
    git(qw(rm -q link));
    git('update-index','--add','--cacheinfo',"160000,$oid,external");
    git(qw(commit -qm gitlink));
    eval { GitSnapshot::write_tree("$root/.git",git(qw(rev-parse HEAD)),"$dir/module-$format",0) };
    like($@,qr/Symlinks and submodules/,'no implicit submodule checkout');
}
git(qw(init -q --bare),"$dir/public.git");
eval { ProjectDeliverable::destination("$dir/public.git/refs/heads/extra") };
like($@,qr/repository database/,'no output under bare Git refs');
done_testing;
