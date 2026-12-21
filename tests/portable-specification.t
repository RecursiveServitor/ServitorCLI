#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use JSON::PP;
use Encode qw(encode_utf8);
use Test::More;
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
mkdir "$dir/source" or die $!;
chdir "$dir/source" or die $!;
sub put {
    my ($path,$content) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $content or die $!;
    close $fh or die $!;
}
sub get {
    open my $fh,'<:raw',$_[0] or die $!;
    local $/;
    return <$fh>;
}
sub run {
    my ($code,$out,$err) = WorkflowCheck::command('',@_);
    die "@_: $err" if $code;
    return $out;
}
sub one { decode_json(run($cli,@_)) }
sub reject {
    my ($error,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec),@args);
    ok($status && !length($out) && $err =~ $error,"refuse @args ($error)") or diag $out,$err;
}
my @export = qw(export --root);
my @read = qw(read --root);
reject(qr/unbound/,@export,"$dir/unused");
ok(!-e "$dir/state" && !-e "$dir/unused",'no Project or export created during failed inspection');
my $plain = "# Øresund\r\n\r\n## Decision authority\n\n€19.90  \nNo trailing newline";
put('body',encode_utf8($plain));
my @publication = qw(publish --title Ledger --body-file body --operation-id original);
my $first = one(qw(telos spec),@publication);
is($first->{body},$plain,'publication preserves mixed line endings before export');
is_deeply(one(qw(telos spec),@publication),$first,'identical publication replay returns the same revision');
put('body',encode_utf8($plain =~ s/\r\n/\n/gr));
reject(qr/publication_replay_conflict/,@publication);
my $id = $first->{id};
reject(qr/unbound/,@export,"$dir/unused");
my $binding = one(qw(project specification --adopt),$id);
reject(qr/No matching/,@export,"$dir/unused",qw(--revision 2));

# Seed two real publication rows with the structured records normally
# supplied by an interview. The last amendment retires one Feature.
my $authority = {version=>1,decisions=>[
    {id=>'units',kind=>'delegated',value=>'Choose units',basis=>'Operator delegates'}],
    technical=>[{id=>'units',value=>'Øre',basis=>'Exact arithmetic'}]};
my $graph = TelosContracts::empty();
for my $rev (2,3) {
    my $ledger = {kind=>'system',id=>'ledger',operator=>"Ledger $rev\n€",depends_on=>[],technical=>['units']};
    my $report = {kind=>'feature',id=>'report',operator=>"Show totals.\n",depends_on=>['ledger'],technical=>[]};
    my $proposal = {version=>1,entities=>[$ledger,$report],retired=>[]};
    if ($rev==2) { push @{$proposal->{entities}},{%$report,id=>'print'} }
    else { push @{$proposal->{retired}},'print' }
    $graph = TelosContracts::snapshot(TelosContracts::serialize($proposal),$authority,$graph,$authority,0);
    my $body = "Totals · version $rev.  \n\n" . TelosContracts::appendix($graph) . TelosAuthority::appendix($authority);
    put('body',encode_utf8($body));
    one(qw(telos spec publish --id),$id,'--expected',$rev-1,qw(--body-file body));
    # Direct amendments cannot bypass existing authority. Attach the
    # historical records after the last low-level publication.
    put("$rev.json",encode_json($graph));
}
my $db = "$dir/state/servitor/telos.sqlite3";
for my $rev (2,3) {
    my $a = TelosObligations::quote(TelosAuthority::serialize($authority));
    my $c = TelosObligations::quote(get("$rev.json"));
    run('sqlite3',$db,"INSERT INTO spec_authority VALUES('$id',$rev,$a);
        INSERT INTO spec_contracts VALUES('$id',$rev,$c);");
}

mkdir "$dir/empty" or die $!;
symlink "$dir/empty","$dir/alias" or die $!;
reject(qr/Expected directory/,@export,"$dir/alias/");
ok(!-e "$dir/empty/project.md",'symlinked destination remains empty');
my $before = get($db);
my ($latest,@snapshots);
for my $rev (1,2,3) {
    my $source = one(qw(telos spec show --id),$id,'--revision',$rev);
    my $expected = {project_id=>$binding->{project_id},spec_id=>$id,
        map { $_=>$source->{$_} } grep { exists $source->{$_} } qw(title body revision contracts authority)};
    my ($digest,$bytes);
    for my $embedded (0,1) {
        my $name = $embedded ? 'Ledger' : 'Ledger.Specification';
        my $repo = "$dir/rev $rev $name";
        my $suffix = $embedded ? '/specification' : '';
        my $root = "$repo$suffix/";
        run(qw(git init -q),$repo);
        my $receipt = one(qw(telos spec),@export,$root,$rev==3 ? () : ('--revision',$rev));
        $digest //= $receipt->{digest};
        is_deeply($receipt,{project_id=>$binding->{project_id},spec_id=>$id,revision=>$rev,digest=>$digest},
            "$name pins publication $rev independent of layout");
        is(get("$root/project.md"),encode_utf8($rev==1 ? $plain : "Totals · version $rev.  \n\n"),
            'project prose preserves exact whitespace and UTF-8');
        if ($rev==1) {
            ok(!-e "$root/systems" && !-e "$root/features",'plain publication remains undecomposed');
        } else {
            is(get("$root/systems/ledger.md"),encode_utf8("Ledger $rev\n€"),'System text');
            is(get("$root/features/report.md"),"Show totals.\n",'Feature text');
            is(-e "$root/features/print.md" ? 1 : 0,$rev==2 ? 1 : 0,'retired entity has no active document');
        }
        run('git','-C',$repo,qw(-c core.autocrlf=true add -A));
        run('git','-C',$repo,qw(-c user.name=Fixture -c user.email=test@example.invalid commit -qm Snapshot));
        run(qw(git clone -q --no-local -c core.autocrlf=true),$repo,"$repo clone");
        local $ENV{XDG_STATE_HOME} = "$dir/offline";
        my $copy = "$repo clone$suffix";
        my $output = run($cli,qw(telos spec),@read,$copy,'--expect-digest',$digest);
        is($output,$bytes,'both layouts give byte-identical JSON') if $embedded;
        $bytes = $output;
        $snapshots[$rev] = $output;
        is_deeply(decode_json($output),{%$expected,digest=>$digest},
            "read exact publication $rev from a clean clone of $name");
        ok(!-e "$dir/offline",'portable read has no database side effects');
        $latest = $copy;
    }
}
is(get($db),$before,'export leaves source ledger untouched');
reject(qr/expected digest/,@read,$latest,'--expect-digest','sha256:'.('0' x 64));
my $manifest = get("$latest/specification.json");
reject(qr/empty directory/,@export,$latest);
is(get("$latest/specification.json"),$manifest,'snapshot retained');
my $original = get("$latest/project.md");
put("$latest/project.md",$original."changed");
reject(qr/digest mismatch/,@read,$latest);
put("$latest/project.md","\xff");
reject(qr/UTF-8/,@read,$latest);
put("$latest/project.md",$original);
put("$latest/features/extra.md",'unlisted');
reject(qr/Unlisted/,@read,$latest);
unlink "$latest/features/extra.md" or die $!;
for my $case (
    [sub { $_[0]{contracts}{entities}[0]{id}='../outside' },qr/Invalid contract/],
    [sub { $_[0]{contracts}{entities}[1]{depends_on}=['print'] },qr/Unknown dependency/],
    [sub { $_[0]{version}=2 },qr/version 1/],
    [sub { $_[0]{approval}='granted' },qr/Invalid specification metadata/]
) {
    my $doc = decode_json($manifest);
    $case->[0]->($doc);
    put("$latest/specification.json",encode_json($doc));
    reject($case->[1],@read,$latest);
    reject($case->[1],qw(inspect --root),$latest);
}
my $proposal = decode_json($manifest);
$proposal->{authority}{technical}[0]{basis} = 'Other';
put("$latest/specification.json",encode_json($proposal));
reject(qr/digest mismatch/,@read,$latest);
is(one(qw(telos spec inspect --root),$latest)->{review}{status},'modified','edited technical basis is inspectable');
put("$latest/specification.json",$manifest);
unlink "$latest/features/report.md" or die $!;
reject(qr/Missing or duplicate/,@read,$latest);
symlink "$dir/source/body","$latest/features/report.md" or die $!;
reject(qr/regular file/,@read,$latest);

# Migrate the original history in one branch transaction, including retired
# contracts and revisions published without an explicit operation ID.
my $destination = "$dir/history";
run(qw(git init -q -b main),$destination);
put("$destination/code","untouched\n");
run(qw(git -C),$destination,qw(add code));
run(qw(git -C),$destination,qw(-c user.name=Fixture -c user.email=test@example.invalid commit -qm Code));
run(qw(git -C),$destination,qw(branch docs));
my @migrate = (qw(migrate --embedded --operation-id backfill --branch docs --repository),$destination);
run('sqlite3',$db,"UPDATE spec_revisions SET body=body||'broken' WHERE revision=2;");
reject(qr/disagrees with specification metadata/,@migrate);
is(run(qw(git -C),$destination,qw(rev-list --count docs)),"1\n",'an invalid middle revision publishes no partial history');
is(one(qw(telos spec tracking))->{state},'untracked','preflight failure leaves local publication active');
run('sqlite3',$db,"UPDATE spec_revisions SET body=substr(body,1,length(body)-6) WHERE revision=2;");
my $result = one(qw(telos spec),@migrate);
is($result->{revision},3,'complete verified history activates');
is(run(qw(git -C),$destination,qw(show docs:code)),"untouched\n",'preserve unrelated implementation files');
run(qw(git clone --no-local -q -b docs),$destination,"$dir/migrated");
for my $rev (1..3) {
    my $entry = $result->{history}[$rev-1];
    is($entry->{ref},"telos:spec:$id:$rev","exact reference for revision $rev");
    like(run(qw(git -C),"$dir/migrated",qw(log -1 --format=%B),$entry->{commit}),
        qr/^Telos-Ref: \Q$entry->{ref}\E$/m,'historical commit names the original Telos revision');
    run(qw(git -C),"$dir/migrated",qw(checkout -q --detach),$entry->{commit});
    local $ENV{XDG_STATE_HOME} = "$dir/offline";
    my $copy = run($cli,qw(telos spec read --expect-digest),$entry->{digest},'--root',"$dir/migrated/specification");
    is($copy,$snapshots[$rev],"migrated revision $rev reads identically to the independent export");
}
ok(!-e "$dir/offline",'historical commits work without the ledger');

{
    local $ENV{XDG_STATE_HOME} = "$dir/offline";
    my $history = one(qw(telos spec history --json --repository),"$dir/migrated");
    is_deeply([map { [$_->{commit},$_->{digest}] } @{$history->{history}}],
        [map { [$_->{commit},$_->{digest}] } @{$result->{history}}],
        'discover the migrated publications and their digests from Git alone');
}
my $ledger = get($db);
for my $from (1..3) {
    for my $to ($from..3) {
        my @local = (qw(telos spec diff --from),$from,'--to',$to);
        my $expected = one(@local,'--json');
        my $published = run($cli,@local);
        my ($a,$b) = map { $result->{history}[$_-1]{commit} } ($from,$to);
        local $ENV{XDG_STATE_HOME} = "$dir/offline";
        local $ENV{XDG_CONFIG_HOME} = "$dir/unconfigured";
        my @git = (qw(telos spec diff --repository),"$dir/migrated",'--from',$a,'--to',$b);
        is_deeply(one(@git,'--json'),{%$expected,from_commit=>$a,to_commit=>$b,approval=>'unverified'},
            "Git reproduces publication data for $from to $to");
        my $text = run($cli,@git);
        like($text,qr/approval unverified\n\Q$a\E .* \Q$b\E\n/,"Git identifies both commits for $from to $to");
        is($text =~ s/\A[^\n]*\n[^\n]*\n//r,$published =~ s/\A[^\n]*\n//r,
            "Git reproduces publication changes for $from to $to");
    }
}
ok(!-e "$dir/offline" && !-e "$dir/unconfigured",'Git comparisons need no local state');
is(get($db),$ledger,'comparisons leave the publication ledger unchanged');
reject(qr/No portable specification/,qw(diff --repository),"$dir/migrated",qw(--from HEAD~3));
done_testing;
