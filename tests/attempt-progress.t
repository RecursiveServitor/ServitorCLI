#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Fcntl qw(:flock);
use Test::More;

local $ENV{XDG_STATE_HOME} = tempdir(CLEANUP=>1);
local $ENV{SERVITOR_ATTEMPT_ID} = my $id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
require AttemptProgress;
sub latest { AttemptProgress::latest($id) }
is(latest(),undef,'a silent provider has no observation');
AttemptProgress::emit("No\x01 control characters");
is(latest()->{text},'No control characters','use the adapter progress stream');
AttemptProgress::emit('x' x 1000) for 1..24;
my $end = "\x{1f4dd}" x 1000;
AttemptProgress::emit($end);
ok(AttemptProgress::read_page($id,0)->{more},'first page has older events');
is(latest()->{text},$end,'tail read covers long multibyte records beyond the first page');
AttemptProgress::emit('y' x 1000) for 1..270;
ok(latest()->{truncated},'a capped log cannot claim recent activity');
my $file = AttemptProgress::path($id);
open my $out,'>>',$file or die $!;
flock($out,LOCK_EX) or die $!;
ok(latest()->{unavailable},'a writer does not block the graph');
close $out or die $!;
open $out,'>',$file or die $!;
print {$out} '{"at":5,"text":"unfinished';
close $out or die $!;
ok(latest()->{unavailable},'partial records are unavailable');
unlink $file or die $!;
symlink '/dev/null',$file or die $!;
ok(latest()->{unavailable},'never follow a substituted path');
done_testing;
