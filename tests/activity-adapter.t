#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Test::More;
use JSON::PP;
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
local $ENV{TMPDIR} = $dir;
local $ENV{PATH} = "$dir:/usr/bin:/bin";
save_bytes('codex',<<'STUB');
#!/usr/bin/env perl
use strict;
use warnings;
my $prompt = do { local $/; <STDIN> };
die 'missing cost' unless $prompt =~ /Observed baseline/;
die 'wrong workspace' unless -f 'activity' && -f 'sample.tsv';
die 'missing sandbox' unless grep { $_ eq 'workspace-write' } @ARGV;
my ($output) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '-o' } 0..$#ARGV;
open my $f,'>',$output or die $!;
print {$f} "Retain the original.\n";
print "Provider output before the result.\n";
STUB
chmod 0700,'codex' or die $!;
open my $pipe,'-|',$^X,"$FindBin::Bin/../docs/workflow-examples/activity/live",'--live' or die $!;
my @lines = <$pipe>;
close $pipe or die 'trial failed';
my ($project) = $lines[0] =~ /^Trial directory (.+)$/;
is(scalar @lines,3,'provider prose kept out of the workflow response');
my $refs = decode_json($lines[-1]);
like($refs->{program},qr/^sha256:/,'terminal transition captured program');
is($refs->{program},$refs->{before},'unchanged program is a legitimate result');
my ($attempt) = glob "$project/.servitor/attempts/*";
is(read_bytes("$attempt/provider.log"),"Provider output before the result.\n",'separate provider log');
is(read_bytes("$attempt/answer"),"Retain the original.\n",'answer preserved');
done_testing;
