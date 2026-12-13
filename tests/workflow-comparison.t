#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use lib "$FindBin::Bin/../lib";
use WorkflowCheck ();
use Digest::SHA qw(sha256_hex);

my $cli="$FindBin::Bin/../bin/servitor";
my $tmp=tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME}="$tmp/state";
END { chdir '/' }
sub project {
    my ($dir)=@_;
    system('git','init','-q',$dir)==0 or die;
    chdir $dir or die $!;
    mkdir '.servitor' or die $!;
}
sub put {
    my ($file,$content)=@_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref($content) ? encode_json($content) : $content;
    close $fh or die $!;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out=map { decode_json($_) } <$fh>;
    close $fh or die "Failed: @_";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }
sub git {
    open my $fh,'-|','git',@_ or die $!;
    local $/;
    my $out=<$fh> // '';
    close $fh or die "git @_ failed";
    $out =~ s/\n\z//;
    return $out;
}
project("$tmp/main");
put('input','pinned');
git(qw(add input));
git('-c','user.name=Test','-c','user.email=test@example.org','commit','-qm','inputs');
my $commit=git(qw(rev-parse HEAD));
put('input','live');
put('secret','private');
put('spec','Produce output');
my $spec=one(qw(telos spec publish --title Test --body-file spec));
my $work=one(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file spec --criteria-file spec));
put('.servitor/workflows.json',{version=>1,workflows=>{live=>'live.json'}});
my $script=<<'SCRIPT';
#!/usr/bin/perl
use strict;
use warnings;
use JSON::PP;
local $/;
my $q=decode_json(<STDIN>);
my $label='LABEL';
die "host visible" if -e $q->{refs}{host} || -e 'secret' || exists $ENV{PRIVATE_TEST};
open my $f,'<','input' or die $!;
die "wrong tree" unless <$f> eq 'pinned';
my @paths=('answer',"$ENV{XDG_STATE_HOME}/answer");
my $first=$q->{visit} eq 'write';
for my $path (@paths) {
    if ($first) {
        die "shared destination" if -e $path;
        open my $out,'>',$path or die $!;
        print {$out} $label;
        close $out or die $!;
    } else {
        open my $in,'<',$path or die $!;
        die "lost state" unless <$in> eq $label && $q->{refs}{owner} eq $label;
    }
}
my $refs=$first ? {owner=>$label} : {report=>"$label $q->{refs}{value}"};
print encode_json({outcome=>'ok',refs=>$refs});
SCRIPT
for my $id (qw(live trial judge)) {
    put($id,$script =~ s/LABEL/$id/r);
    chmod 0700,$id or die $!;
    put("$id.json",{version=>1,id=>$id,
        definition=>{initial=>'write',states=>[qw(write read done)],terminal=>['done'],transitions=>[
            {name=>'inspect',from=>'write',to=>'read',requires=>['owner']},
            {name=>'finish',from=>'read',to=>'done',requires=>['report']}]},
        policy=>{states=>{write=>{executor=>$id,outcomes=>{ok=>'inspect'}},
            read=>{executor=>$id,outcomes=>{ok=>'finish'}}}}});
}
local $ENV{PRIVATE_TEST}='not inherited';
my $case={inputs=>{host=>"$tmp/main/secret",value=>'same'},grants=>{}};
put('request',{operation_id=>'test',work=>$work->{ref},selection=>'live',proposed=>'trial.json',
    evaluator=>'judge.json',failure=>'Delay',benefit=>'Speed',cases=>{sample=>$case}});
my $proposal=one(qw(project propose --file request));
my $grant={proposal_digest=>$proposal->{digest},case=>'sample',commit=>$commit};
my @run=qw(project compare --id test --case sample --grant grant);
my @get=qw(project comparison --id test --case sample);
put('grant',{%$grant,case=>'other'});
ok(system($cli,@run)!=0,'wrong case denied');
unlink 'grant';
ok(system($cli,@run)!=0,'withdrawn grant denied');
put('grant',$grant);
{
    local $ENV{PATH}='/usr/bin:/bin';
    if (!WorkflowCheck::executable('bwrap')) {
        ok(system($cli,@run)!=0,'missing isolation denied');
    }
}
ok(system($cli,@get)!=0,'no receipt after preflight failure');
SKIP: {
    skip 'Bubblewrap required for execution',13 unless WorkflowCheck::executable('bwrap');
    put('trial',"#!/bin/sh\nexit 1\n");
    ok(system($cli,@run)!=0,'changed candidate executor denied');
    put('trial',$script =~ s/LABEL/trial/r);
    unlink 'trial.json','live.json','judge.json';
    {
        mkdir 'cut' or die $!;
        symlink "$FindBin::Bin/servitor-test-sqlite","cut/sqlite3" or die $!;
        my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
        local $ENV{PATH}="$tmp/main/cut:$ENV{PATH}";
        local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)}=($sqlite,'comparison_reply',"$tmp/cut");
        system($cli,@run);
        ok(-f "$tmp/cut" && ($? & 127)==9,'interrupted after evidence committed before reply');
    }
    put('.servitor/workflows.json',{version=>1,workflows=>{}});
    unlink qw(grant live trial);
    my $row=one(@run);
    is($row->{proposal_digest},$proposal->{digest},'original proposal selected');
    my $runs=$row->{capture}{runs};
    is($runs->{base}{runner}{commit},$commit,'source commit recorded');
    is_deeply($runs->{base}{case},$case,'inputs and grants preserved');
    is($runs->{base}{current}{result}{refs}{report},'live same','baseline retained its own output');
    is($runs->{alternatives}{proposed}{result}{refs}{report},'trial same','candidate retained its own output');
    is_deeply([map {$_->{transition}} @{$runs->{alternatives}{proposed}{result}{history}}],
        [qw(inspect finish)],'actual transitions recorded');
    ok(!-e 'answer' && !-e "$ENV{XDG_STATE_HOME}/answer",'source and controller state untouched');
    is(git(qw(rev-parse HEAD)),$commit,'branch untouched');
    is_deeply(one(@get),$row,'stored evidence survives missing executors');
    is_deeply(one(@run),$row,'retry reads receipt without execution');
    project("$tmp/other");
    ok(system($cli,@get)!=0,'comparison scoped to original project');
}
done_testing();
