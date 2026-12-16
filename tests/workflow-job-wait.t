#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
END { chdir '/' }

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    return @out;
}
sub one { my ($r) = rows(@_); return $r }
sub actions { rows(qw(action list --instance example)) }
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{plan}{units}{credits} }
sub step { one(qw(step --policy policy)) }
sub advance {
    my ($condition) = @_;
    for (1..40) {
        return if $condition->();
        my $r = step();
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        sleep .03;
    }
    die encode_json([rows(qw(action list --instance example))]);
}
sub lines {
    open my $fh,'<',$_[0] or die $!;
    chomp(my @lines = <$fh>);
    return \@lines;
}

sub exercise {
    my ($handle) = @_;
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir, PATH=>"$dir:/usr/bin:/bin", XDG_STATE_HOME=>"$dir/state");
    chdir $dir or die $!;
    make_path('.servitor/providers');
    put('record-session','yes') if $handle;
    put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
    put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
1 while <STDIN>;
if (!-e 'calls' && !-e 'denial') {
    # A nested continuation is a separate provider launch and needs delegation.
    system(q{"$SERVITOR_CLI" job --command /bin/true | "$SERVITOR_CLI" schedule --provider scripted --continue 2>denial}) != 0
        or die "unexpected child launch";
}
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$ctx>);
close $ctx or die $!;
open my $calls,'>>','calls' or die $!;
print {$calls} encode_json({run=>$ENV{SERVITOR_AUTHORIZATION_ID},handle=>$ENV{SERVITOR_RESUME_HANDLE},
    attempt=>$ENV{SERVITOR_ATTEMPT_ID},refs=>$request->{refs},countdown=>$ENV{SERVITOR_COUNTDOWN}}),"\n";
close $calls or die $!;
if (-f 'record-session') {
    system($ENV{SERVITOR_RECORDER},'session_handle',$ENV{SERVITOR_ATTEMPT_ID},'original') == 0 or die;
}
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} $request->{sequence}
    ? '{"outcome":"received","refs":{}}'
    : '{"outcome":"test","refs":{"candidate":"C"}}';
close $result or die $!;
PROVIDER

    # The detached local executor reports the child exit as data. The wrapper succeeds.
    put('check',<<'CHECK',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use Time::HiRes qw(sleep);
my $request = decode_json(do { local $/; <STDIN> });
open my $log,'>>','checks' or die $!;
print {$log} "$request->{refs}{candidate}\n";
close $log or die $!;
for (1..600) { last if -f 'release'; sleep .05 }
die "timed out" unless -f 'release';
system('/bin/sh','-c','exit 7');
die "check interrupted" if $? == -1 || ($? & 127);
print encode_json({outcome=>'report',refs=>{job_exit=>sprintf('%d',$? >> 8)}});
CHECK

    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},
        resources=>{plan=>{}},reports=>{scripted=>['credits']}});
    put('grant',{mode=>'measured',objective=>'Test a wait',operation_id=>'trial',
        allocations=>[{resource=>'plan',unit=>'credits',amount=>2}]});
    my $id = one(qw(authorization create --file grant))->{authorization_id};
    put('definition',{initial=>'work',states=>[qw(work check done)],terminal=>['done'],transitions=>[
        {from=>'work',name=>'submit',to=>'check',requires=>['candidate']},
        {from=>'check',name=>'return',to=>'work',requires=>['job_exit']},
        {from=>'work',name=>'finish',to=>'done',requires=>[]}]});
    put('policy',{definition=>'flow',states=>{
        work=>{provider=>'scripted',outcomes=>{test=>'submit',received=>'finish'}},
        check=>{executor=>"$dir/check",outcomes=>{report=>'return'}}}});
    one(qw(workflow definition publish --id flow --expected 0 --file definition));
    one(qw(workflow instance start --id example --definition flow --revision 1 --authorization-id),$id);

    advance(sub { -s 'checks' });
    step() for 1..3;
    is_deeply(lines('checks'),['C'],'fresh controllers observe a single local execution');
    is(scalar @{lines('calls')},1,'no provider polling while the check is outstanding');
    is(balance($id)->{remaining},1,'first attempt settled');
    like(join(' ',@{lines('denial')}),qr/Countdown reached zero/,'child continuation stays forbidden');
    one(qw(authorization pause --id),$id,qw(--expected 1 --operation-id trial-pause));
    put('release','go');
    advance(sub { grep { $_->{state} eq 'admission_wait' } actions() });
    my $view = one(qw(trace --instance example))->{visits}[0];
    is($view->{runs}[0]{state},'admission_wait','trace looks up current launch state');
    is($view->{runs}[0]{id},$view->{action}{run_id},'current action links to the waiting launch');
    is($view->{next}{kind},'admission_wait','admission is separate from operator feedback');
    is(scalar @{lines('calls')},1,'pause holds the return visit');
    is(balance($id)->{remaining},1,'no spend during pause');
    one(qw(authorization resume --id),$id,qw(--expected 2 --operation-id trial-resume));
    advance(sub { 3 == grep { $_->{state} eq 'applied' } actions() });
    my @calls = map { decode_json($_) } @{lines('calls')};
    is(scalar @calls,2,'one return visit');
    is_deeply([map { $_->{run} } @calls],[$id,$id],'same measured Run');
    isnt($calls[0]{attempt},$calls[1]{attempt},'separately admitted attempts');
    is($calls[0]{countdown},0,'workflow grants no delegation');
    is($calls[1]{handle}//'', $handle, 'offer recorded session only when available');
    is($calls[1]{refs}{candidate},'C','original candidate');
    is($calls[1]{refs}{job_exit},7,'failed job exit passed to returning provider');
    is_deeply(lines('checks'),['C'],'job ran once across pause and resume');
    is(balance($id)->{reported},2,'two measured calls, no other charges');
    chdir '/' or die $!;
}
subtest 'session available' => sub { exercise('original') };
subtest 'fresh provider' => sub { exercise('') };
done_testing;
