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
my $valid=$q->{refs}{value} eq $q->{refs}{expected};
my $refs=$first ? {owner=>$label} : {report=>"$label $q->{refs}{value}",integrity=>$valid?'pass':'mismatch'};
print encode_json({outcome=>'ok',refs=>$refs});
SCRIPT
my $judge=<<'JUDGE';
#!/usr/bin/perl
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
local $/;
my $q=decode_json(<STDIN>);
die "unexpected project data" if -e 'input' || -e 'secret' || -e 'answer';
open my $fh,'<:raw',$q->{refs}{evidence} or die $!;
my $bytes=<$fh>;
die "wrong digest" unless sha256_hex($bytes) eq $q->{refs}{evidence_digest};
die "mutable evidence" if open my $out,'>>',$q->{refs}{evidence};
my $e=decode_json($bytes);
die "purpose missing" unless $e->{work}{spec_body} eq 'Produce output'
    && $e->{work}{instructions} eq 'Produce output'
    && $e->{work}{ref} eq $e->{request}{work} && $e->{request}{benefit} eq 'Speed'
    && $e->{request}{failure} eq 'Delay';
my $refs;
if ($q->{visit} eq 'write') {
    my ($before,$after)=(0,0);
    my @gaps;
    for my $name (sort keys %{$e->{captures}}) {
        my $runs=$e->{captures}{$name}{runs};
        my $original=$runs->{base}{current}{result};
        my $replacement=$runs->{alternatives}{proposed}{result};
        my $expected=$e->{request}{cases}{$name}{expected_result};
        push @gaps,$name unless $replacement->{refs}{integrity} eq $expected;
        $before+=@{$original->{history}};
        $after+=@{$replacement->{history}};
    }
    $refs={owner=>encode_json({before=>$before,after=>$after,gaps=>\@gaps})};
} else {
    my $metrics=decode_json($q->{refs}{owner});
    my $choice=@{$metrics->{gaps}} ? 'reject' : $metrics->{after}<$metrics->{before} ? 'prefer' : 'retain';
    $refs={report=>$choice,scope=>'Checked input integrity only',cost=>'executor visits'};
}
print encode_json({outcome=>'ok',refs=>$refs});
JUDGE
for my $id (qw(live trial judge)) {
    put($id,$id eq 'judge' ? $judge : ($script =~ s/LABEL/$id/r));
    chmod 0700,$id or die $!;
    my $artifact={version=>1,id=>$id,
        definition=>{initial=>'write',states=>[qw(write read done)],terminal=>['done'],transitions=>[
            {name=>'inspect',from=>'write',to=>'read',requires=>['owner']},
            {name=>'finish',from=>'read',to=>'done',requires=>['report']}]},
        policy=>{states=>{write=>{executor=>$id,outcomes=>{ok=>'inspect'}},
            read=>{executor=>$id,outcomes=>{ok=>'finish'}}}}};
    if ($id eq 'live') {
        my $def=$artifact->{definition};
        push @{$def->{states}},'repeat';
        $def->{transitions}[1]{from}='repeat';
        push @{$def->{transitions}},{name=>'recheck',from=>'read',to=>'repeat',requires=>['integrity']};
        my $states=$artifact->{policy}{states};
        $states->{repeat}=$states->{read};
        $states->{read}={executor=>$id,outcomes=>{ok=>'recheck'}};
    }
    put("$id.json",$artifact);
}
local $ENV{PRIVATE_TEST}='not inherited';
my $case={inputs=>{host=>"$tmp/main/secret",value=>'same',expected=>'same'},grants=>{},expected_result=>'pass'};
put('request',{operation_id=>'test',work=>$work->{ref},selection=>'live',proposed=>'trial.json',
    evaluator=>'judge.json',failure=>'Delay',benefit=>'Speed',cases=>{sample=>$case,alternate=>{inputs=>{%{$case->{inputs}},value=>'wrong'},grants=>{},expected_result=>'mismatch'}}});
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
    skip 'Bubblewrap required for execution',17 unless WorkflowCheck::executable('bwrap');
    put('trial',"#!/bin/sh\nexit 1\n");
    ok(system($cli,@run)!=0,'changed candidate executor denied');
    subtest 'same reduction with an undetected defect' => sub {
        my $shortcut=$script =~ s/LABEL/trial/r;
        $shortcut =~ s/my \$valid=.*?;/my \$valid=1;/;
        put('trial',$shortcut);
        put('shortcut',{%{$proposal->{snapshot}{request}},operation_id=>'shortcut'});
        my $bad=one(qw(project propose --file shortcut));
        my %captures;
        for my $name (qw(sample alternate)) {
            put('other-grant',{proposal_digest=>$bad->{digest},case=>$name,commit=>$commit});
            my $c=one(qw(project compare --id shortcut --grant other-grant --case),$name);
            $captures{$name}=$c->{capture}{digest};
        }
        put('other-grant',{proposal_digest=>$bad->{digest},assessment_id=>'first',captures=>\%captures});
        my $assessment=one(qw(project assess --id shortcut --assessment first --grant other-grant));
        my $refs=$assessment->{receipt}{result}{refs};
        is_deeply(decode_json($refs->{owner}),{before=>6,after=>4,gaps=>['alternate']},
            'same visit count hides a failure');
        is($refs->{report},'reject','evaluator rejects shortcut despite lower cost');
    };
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
    my @assess=qw(project assess --id test --assessment first --grant evaluation);
    my @list=qw(project assessments --id test);
    my @show=(@list,qw(--assessment first));
    my $recovered=one(@get);
    my $approval={proposal_digest=>$proposal->{digest},assessment_id=>'first',
        captures=>{sample=>$recovered->{capture}{digest}}};
    put('evaluation',$approval);
    ok(system($cli,@assess)!=0,'a missing case prevents a partial assessment');
    put('grant',{%$grant,case=>'alternate'});
    my $second=one(qw(project compare --id test --case alternate --grant grant));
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
    subtest 'assessment after comparison recovery' => sub {
        ok(system($cli,@assess)!=0,'partial grant cannot omit a case');
        put('evaluation',$grant);
        ok(system($cli,@assess)!=0,'comparison grant cannot authorize evaluation');
        $approval->{captures}{alternate}=$second->{capture}{digest};
        put('evaluation',$approval);
        put('judge',"#!/bin/sh\nexit 1\n");
        ok(system($cli,@assess)!=0,'changed evaluator bytes rejected');
        is(scalar rows(@list),0,'no failed attempt became a judgment');
        put('judge',$judge);
        put('spec','Revised Work');
        one(qw(telos work revise --id),$work->{id},qw(--expected 1 --instructions-file spec --criteria-file spec));
        {
            my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
            local $ENV{PATH}="$tmp/main/cut:$ENV{PATH}";
            local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)}=($sqlite,'assessment_reply',"$tmp/judgment");
            system($cli,@assess);
            ok(-f "$tmp/judgment" && ($? & 127)==9,'interrupted after judgment commit before reply');
        }
        unlink qw(judge evaluation);
        my $saved=one(@assess);
        is_deeply($saved,one(@show),'lost response recovered without executor or authority');
        is_deeply($saved->{receipt}{grant},$approval,'judgment cites both exact captures');
        my $findings=$saved->{receipt}{result}{refs};
        is_deeply(decode_json($findings->{owner}),{before=>6,after=>4,gaps=>[]},
            'both inputs classified correctly with fewer actual executor visits');
        is($findings->{report},'prefer','pinned evaluator recommends the improvement');
        is($findings->{scope},'Checked input integrity only','scope stays explicit');
        is($second->{capture}{runs}{alternatives}{proposed}{result}{refs}{integrity},'mismatch',
            'candidate catches the adverse input');
        my @again=qw(project assess --id test --assessment second --grant evaluation);
        put('judge',$judge);
        chmod 0700,'judge' or die $!;
        put('evaluation',$approval);
        ok(system($cli,@again)!=0,'new assessment needs separate authority');
        put('evaluation',{%$approval,assessment_id=>'second'});
        my $later=one(@again);
        is($later->{receipt}{evidence_digest},$saved->{receipt}{evidence_digest},'reassessment cites identical evidence');
        is_deeply(one(@show),$saved,'earlier judgment preserved');
        is(scalar rows(@list),2,'one record per assessment');
        is_deeply(one(@get),$row,'original comparison preserved');
        ok(!-e 'answer','no evaluator output in live project');
    };
    project("$tmp/other");
    ok(system($cli,@get)!=0,'comparison scoped to original project');
    is(scalar rows(@list),0,'assessment history is project scoped');
}
done_testing();
