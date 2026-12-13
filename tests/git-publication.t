#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Test::More;
use GitPublication ();

my $dir = tempdir(CLEANUP=>1);
chdir $dir or die $!;
END { chdir '/' }
sub capture {
    open my $fh,'-|',@_ or die $!;
    local $/;
    my $out = <$fh> // '';
    my $ok = close $fh;
    return ($ok,$out,$?);
}
sub git {
    my ($ok,$out) = capture('git',@_);
    die "git @_ failed" unless $ok;
    chomp $out;
    return $out;
}
git(qw(init -q -b main));
git(qw(config user.name Fixture));
git(qw(config user.email fixture@example.invalid));
sub commit {
    git(qw(commit -q --allow-empty -m),$_[0]);
    return git(qw(rev-parse HEAD));
}
my $base = commit('base');
my $ref = 'refs/heads/delivery';
git('branch','delivery');
my $candidate = commit('candidate');
my $tip = commit('later');
my $intent = {ref=>$ref,expected=>$base,candidate=>$candidate,verification=>'report'};
sub state { return GitPublication::observe($_[0],\&capture)->{state} }
is(state($intent),'absent','direct fast-forward available');
is(state({%$intent,ref=>'refs/heads/main'}),'present','already landed even on a checked out branch');
is(state({%$intent,expected=>$tip}),'conflict','moved branch cannot be advanced');
git('symbolic-ref','refs/heads/alias',$ref);
is(state({%$intent,ref=>'refs/heads/alias'}),'conflict','symbolic branch cannot be published');
git('switch','-q','delivery');
is(state($intent),'conflict','active checkout precludes update');
my $other = commit('other');
git('switch','-q','main');
is(state({%$intent,expected=>$other}),'conflict','divergence requires fresh evidence');
git('update-ref',$ref,$base,$other);

for my $case (['symbolic-ref',128],['rev-parse',128],['landed',124],['forward',128],['worktree',1],['landed',9,1]) {
    my ($failure,$code,$signal) = @$case;
    my $writes = 0;
    my $run = sub {
        my $op = $_[1];
        $op = $_[3] eq $candidate ? 'landed' : 'forward' if $op eq 'merge-base';
        return (0,'',$signal ? $code : $code << 8) if $op eq $failure;
        ++$writes if $op eq 'update-ref';
        return capture(@_);
    };
    is(GitPublication::observe($intent,$run)->{state},'unknown',"$failure $code cannot establish absence");
    is(GitPublication::apply($intent,$run)->{state},'unknown',"$failure $code cannot authorize publication");
    is($writes,0,'no update attempted');
}

my $veto = GitPublication::apply($intent,sub {
    die 'unexpected write' if $_[1] eq 'update-ref';
    return capture(@_);
},sub {
    is($_[0]{verification},'report','policy sees the pinned report');
    return 'counterexample';
});
is_deeply($veto,{state=>'conflict',reason=>'counterexample'},'policy objection prevents a fresh write');
is(git('rev-parse',$ref),$base,'branch unchanged after objection');

my $attempts = 0;
my $lost = GitPublication::apply($intent,sub {
    return capture(@_) unless $_[1] eq 'update-ref';
    ++$attempts;
    is_deeply([@_],[qw(git update-ref --no-deref),$ref,$candidate,$base],'conditional update uses pinned base');
    git(@_[1..$#_]);
    return (0,'',124 << 8);
});
ok($lost->{reconciled},'lost acknowledgement resolved from branch');
is($attempts,1,'no second write');
is(git('rev-parse',$ref),$candidate,'candidate landed');
my $replay = GitPublication::apply($intent,\&capture,sub { die "cannot veto a landed write" });
is_deeply($replay->{result},$lost->{result},'replay and reconciliation agree');
git('update-ref',$ref,$tip,$candidate);
is_deeply(GitPublication::observe($intent,\&capture)->{result},
    {outcome=>'integrated',refs=>{candidate=>$candidate,integrated_commit=>$candidate,
    target_revision=>$tip,verification=>'report'}},'advanced target reports approved candidate and observed tip');
git('update-ref',$ref,$base,$tip);
my $race = GitPublication::apply($intent,sub {
    return capture(@_) unless $_[1] eq 'update-ref';
    git('update-ref',$ref,$other,$base);
    return (0,'',128 << 8);
});
is($race->{state},'unknown','failed write retains reservation for recovery');
is(git('rev-parse',$ref),$other,'concurrent head preserved');
done_testing();
