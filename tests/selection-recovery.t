#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use Cwd qw(abs_path);
use Test::More;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;
use lib "$FindBin::Bin/../docs/workflow-examples/activity";
use SelectionWorkflow;
use Selection;
use IPC::Open2;

my $root = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{TMPDIR} = $root;
local $ENV{PATH} = "$root:/usr/bin:/bin";
my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $examples = "$FindBin::Bin/../docs/workflow-examples";
# Synchronous scheduler, as in workflow-recovery.t. No network or model.
save_bytes("$root/at",<<'AT');
#!/bin/sh
set -eu
file=$(mktemp)
cat > "$file"
sh "$file" >&2 || :
rm -f -- "$file"
echo 'job 1 at now' >&2
AT
chmod 0700,"$root/at" or die $!;
local $ENV{SERVITOR_CLI} = $cli;
my $source = "$examples/activity";
my $archive = decode_json(read_bytes("$source/selection-receipt.json"));
my $record = {ordered_uses=>1,selector=>'offline replay',instructions=>$archive->{instructions},
    evaluation=>$archive->{evaluation},rounds=>[]};
for my $case (qw(lost stale revoked missing)) {
    subtest $case => sub {
        my $dir = tempdir(DIR=>$root);
        chdir $dir or die $!;
        local $ENV{XDG_STATE_HOME} = "$dir/state";
        mkdir '.servitor' or die $!;
        copy("$examples/improvement/Project.pm",'Project.pm') or die $!;
        copy("$source/evaluation.json",'evaluation.json') or die $!;
        SelectionWorkflow::install($source);
        my $base = store_bytes(read_bytes("$source/activity"));
        my $candidate = store_bytes(read_bytes("$source/candidate"));
        save_bytes('.servitor/withheld.tsv',"1\ta\n");
        my $grant = '.servitor/selection-grant.json';
        save_bytes($grant,encode_json({map { $_=>[$base,$candidate] } qw(batch tiny)}));
        my $path = '.servitor/current.json';
        save_bytes($path,encode_json({revision=>0,callers=>{batch=>$base,tiny=>$base}}));
        # Instrument the disposable executables before Servitor pins them.
        my $stage = read_bytes('select-stage');
        $stage =~ s/^my \$answer =/open my \$log,'>>','calls' or die \$!; print {\$log} "called\\n"; close \$log;\nmy \$answer =/m or die;
        if ($case eq 'lost' || $case eq 'missing') {
            my $fault = $case eq 'missing' ? 'unlink "$dir/completed.json" or die $!;' : '';
            my $module = read_bytes('Invocation.pm');
            $module =~ s/^        emit\(/    if (\$outcome eq 'selected' \&\& !\$refs->{release}) { $fault exit 0 }\n    emit(/m or die;
            save_bytes('Invocation.pm',$module);
        }
        save_bytes('select-stage',$stage);
        my $effect = read_bytes('select-effect');
        my $hook = <<'HOOK';
open my $log,'>>','writes' or die $!;
print {$log} "$id\n";
close $log;
HOOK
        if ($case eq 'stale') {
            # A competing writer wins after observe, before the adapter takes the lock.
            my $race = 'Selection::apply(0,{tiny=>decode_json(read_bytes(".servitor/selection-grant.json"))->{tiny}[1]},$candidate) if $ARGV[0] eq "apply";';
            $effect =~ s/^my \$lock =/$race\nmy \$lock =/m or die;
        }
        $hook .= 'save_bytes(".servitor/selection-grant.json","{}");' if $case eq 'revoked';
        $effect =~ s/^my \$edit =/$hook\nmy \$edit =/m or die;
        if ($case eq 'lost') {
            $effect =~ s/^    present\(decode_json/    exit 0;\n    present(decode_json/m or die;
        }
        save_bytes('select-effect',$effect);
        save_bytes('brief',encode_json({id=>'trial',title=>'Trial',brief=>store_json($record)}));
        api(qw(project brief --file brief));
        my ($trace,$last);
        for (1..100) {
            $last = api('step');
            $trace = api(qw(executor trace trial));
            last if $trace->{instance}{terminal} || ($last->{event}//'') =~ /blocked|failed|recovery_unresolved/;
            select undef,undef,undef,.12;
        }
        diag encode_json($last) unless $trace->{instance}{terminal} || $case eq 'missing';
        my $history = $trace->{history};
        my $current = decode_json(read_bytes($path));
        my $n = $case eq 'lost' ? 2 : 1;
        is(-f 'calls' ? read_bytes('calls') : '',"called\n" x $n,'one answer per decision');
        if ($case eq 'missing') {
            is(scalar @$history,0,'no accepted result');
            ok(!-e 'writes','no write');
            is(api(qw(action list --instance trial))->{state},'recovery_blocked','missing completion stays unresolved');
            return;
        }
        ok($trace->{instance}{terminal},'terminal') or return;
        my @writes = split /\n/,read_bytes('writes');
        is(scalar @writes,$n,'one apply per transaction');
        my $report = api(qw(executor get),$history->[-1]{refs}{report});
        if ($case eq 'lost') {
            is_deeply([map { $_->{name} } @$history],[qw(proposed recorded revised updated observed)],'both rounds recovered');
            is($current->{revision},2,'two committed edits');
            my $first = $report->{rounds}[0]{edit};
            my $intent = {operation_id=>$first->{operation},candidate=>$first->{candidate},target=>'selection'};
            my $pid = open2(my $out,my $in,$^X,'select-effect','observe');
            print {$in} encode_json($intent);
            close $in;
            my $response = decode_json(<$out>);
            waitpid($pid,0);
            is($response->{release},$history->[1]{refs}{release},'older receipt survives second edit');
            is_deeply(decode_json(read_bytes($path)),$current,'observation leaves new pointer alone');
            is_deeply([map { $_->{edit}{operation} } @{$report->{rounds}}],\@writes,'original operations recovered');
        } else {
            is($history->[-1]{name},'first_conflict','executor receives refusal');
            like($report->{transaction}{refused},$case eq 'stale' ? qr/stale/ : qr/outside grant/,'reason retained');
            is_deeply($report->{observed},$current,'executor sees current selection');
            is($current->{callers}{tiny},$case eq 'stale' ? $candidate : $base,'preserve competitor');
            is($current->{revision},$case eq 'stale' ? 1 : 0,'no conflicting write');
            is($current->{callers}{batch},$base,'batch untouched');
        }
    };
}
done_testing;
