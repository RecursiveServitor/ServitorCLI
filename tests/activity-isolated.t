#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use lib "$FindBin::Bin/../docs/workflow-examples/activity";
use Project;
use Isolated;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use Test::More;
use Time::HiRes qw(time sleep);

my $examples = "$FindBin::Bin/../docs/workflow-examples";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{SERVITOR_CLI} = abs_path("$FindBin::Bin/../bin/servitor");
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
mkdir '.servitor' or die $!;
my $held = "$dir/.servitor/withheld.tsv";
my $input = join '',map { int($_/6)."\tu".(($_*73 + int($_/13))%317)."\n" } 0..5999;
save_bytes($held,$input);
ok(Isolated::probe($held),'host read, write, network and fork restrictions verified');
is(read_bytes($held),$input,'host input survived probe');

copy("$examples/improvement/Project.pm",'Project.pm') or die $!;
for my $file (qw(Isolated.pm Reference.pm evaluate revise evaluation.json)) {
    copy("$examples/activity/$file",$file) or die $!;
}
chmod 0700,'evaluate','revise' or die $!;
save_bytes('.servitor/workflows.json',encode_json({version=>1,entry_points=>{brief=>'evaluation'},
    workflows=>{evaluation=>'evaluation.json'}}));
my $receipt = decode_json(read_bytes("$examples/activity/receipt.json"))->{transition}{refs};
my $base = store_bytes(read_bytes("$examples/activity/activity"));
my $program = read_bytes("$examples/activity/candidate");
my $candidate = store_bytes($program);
is($candidate,$receipt->{program},'same provider artifact imported by ref');
is($base,$receipt->{before},'same baseline');
my $incorrect = $program;
$incorrect =~ s/<= \$time - 60/< \$time - 60/ or die 'missing boundary';
my $bad = store_bytes($incorrect);
sub grant {
    save_bytes('.servitor/evaluation.json',encode_json({allow=>[@_],input=>sha256_hex($input)}));
}
sub artifact { api(qw(executor get),$_[0]) }
sub evaluate {
    my ($id,$ref) = @_;
    save_bytes('brief',encode_json({id=>$id,title=>'Evaluate activity report',
        brief=>encode_json({program=>$ref,allow=>[$ref]})}));
    api(qw(project brief --file brief));
    my $end = time+45;
    while (time < $end) {
        my $step = api('step');
        die encode_json($step) if ($step->{event}//'') =~ /blocked|failed|recovery/;
        my $trace = api(qw(executor trace),$id);
        if ($trace->{instance}{terminal}) {
            is(read_bytes($held),$input,"$id preserved held input");
            return $trace->{history};
        }
        sleep .05 if $step->{status};
    }
    die "timeout: $id";
}

grant($base,$bad);
my $denied = evaluate('unapproved',$candidate);
is($denied->[0]{name},'no_grant','self-asserted permission ignored');
is(artifact($denied->[0]{refs}{refusal})->{program},$candidate,'decline cites proposed bytes');
my $original = evaluate('original',$base);
my $baseline = artifact($original->[0]{refs}{first});
is_deeply([map { $_->{match} } @{$baseline->{checks}}],[1,0,1],'oracle catches baseline parser defect');

my $limited = evaluate('limited',$bad);
is($limited->[1]{refs}{revision},$candidate,'later executor proposed a corrected artifact');
is($limited->[2]{name},'no_revision_grant','correction conveys no new authority');
my $initial = artifact($limited->[0]{refs}{first});
is($initial->{checks}[0]{match},0,'invalid program fails at exact expiry');
is($initial->{checks}[0]{runs}[0]{status},0,'process success did not imply correct output');

grant($base,$bad,$candidate);
my $direct = evaluate('provider',$candidate);
my $checked = artifact($direct->[0]{refs}{first});
is_deeply([map { $_->{match} } @{$checked->{checks}}],[1,1,1],'authorized provider bytes pass independently');
my $history = evaluate('authorized',$bad);
my $first = $history->[0]{refs}{first};
my $last = artifact($history->[2]{refs}{second});
is($last->{previous},$first,'second evaluation links back to failed evidence');
is(artifact($first)->{program},$bad,'original result retained');
is($last->{program},$candidate,'corrected artifact equals the live submission');
is_deeply([map { $_->{match} } @{$last->{checks}}],[1,1,1],'corrected program passes all three cases');
is_deeply(artifact($limited->[0]{refs}{first}),$initial,'earlier report still readable');
is($last->{checks}[2]{input},sha256_hex($input),'batch measurement bound to held input');
sub median {
    my ($report) = @_;
    my @times = sort { $a <=> $b } map { $_->{seconds} } @{$report->{checks}[2]{runs}};
    is(scalar @times,3,'three measured batch runs');
    return $times[1];
}
diag(sprintf '6000 rows including isolation launch: baseline %.6fs, candidate %.6fs',
    median($baseline),median($checked));
done_testing;
