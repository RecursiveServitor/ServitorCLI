package ProjectFixture;
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);
use WorkflowCheck ();
use Exporter 'import';
our @EXPORT = qw(put one rows until_event install_fixture concurrent);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
sub put {
    my ($path,$body,$exec) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref $body ? encode_json($body) : encode_utf8($body);
    close $fh or die $!;
    chmod 0700,$path or die $! if $exec;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map {decode_json($_)} split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($event) = @_;
    for (1..55) {
        my $step = one('step');
        my $got = $step->{event} // '';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery/;
        sleep .03 if $step->{status};
    }
    die "Never reached $event\n";
}

sub install_fixture {
    put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
    put('atq',"#!/bin/sh\nexit 0\n",1);
    put('codex',"#!/bin/sh\nexit 77\n",1);
    put('interviewer',<<'SCRIPT',1);
#!/usr/bin/env perl
use JSON::PP;
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die;
print {$out} encode_json({outcome=>'draft',refs=>{draft=>"# Caf\x{e9}\n\nPay \x{20ac}19.90.\n"}});
SCRIPT
    put('writer',<<'SCRIPT',1);
#!/usr/bin/env perl
use JSON::PP;
open my $in,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die;
my $req = do { local $/; decode_json(<$in>) };
open my $log,'>>',"$ENV{FIXTURE}/launched" or die;
print {$log} "$req->{visit}\n";
my $answer = $req->{visit} eq 'draft'
    ? {outcome=>'propose',refs=>{draft=>$req->{initial_refs}{intent}.($req->{initial_refs}{base_body}//'')}}
    : {outcome=>'ready',refs=>{intent=>$req->{initial_refs}{brief},basis=>'Saved brief',deliverables=>'Receipt',
        authority=>'{"version":1,"decisions":[],"technical":[]}',contracts=>'{"version":1,"entities":[],"retired":[]}'}};
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die;
print {$out} encode_json($answer);
SCRIPT
    my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
    mkdir 'cut' or die $!;
    put('cut/sqlite3',<<'SCRIPT',1);
#!/bin/bash
set -eu
if [[ $PWD == "$FIXTURE/Ledger" && "$*" == *"$DB_SUFFIX"* ]]; then
    input=$(mktemp)
    trap 'rm -f "$input"' EXIT
    cat > "$input"
    "$SQLITE" "$@" < "$input"
    if grep -Fq "$MATCH" "$input"; then
        touch "$FIXTURE/cut/$DB_SUFFIX"
        kill -KILL "$PPID"
    fi
    exit 0
fi
exec "$SQLITE" "$@"
SCRIPT
    return $sqlite;
}

sub concurrent {
    my @children;
    for my $n (1,2) {
        my $pid = fork() // die $!;
        if (!$pid) {
            open STDOUT,'>',"result$n" or die $!;
            exec $cli,@_ or die $!;
        }
        push @children,$pid;
    }
    my @results;
    for my $n (1,2) {
        waitpid($children[$n-1],0);
        is($?,0,'concurrent replay succeeded');
        open my $fh,'<',"result$n" or die $!;
        push @results,decode_json(<$fh>);
    }
    return @results;
}

1;
