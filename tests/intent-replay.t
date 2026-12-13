#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin";
use IntentReplay ();

my $start=getcwd();
my $dir=tempdir(CLEANUP=>1);
chdir $dir or die $!;
sub git { return IntentReplay::lines('git',@_) }
sub put {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
git('init','-q');
put('alpha.txt',"alpha\n");
put('usage.txt',"alpha usage\n");
my $prior;
for my $excluded (0,1) {
    put('.gitattributes',$excluded ? "usage.txt export-ignore\n" : "usage.txt -export-ignore\n");
    git('add','.');
    git('-c','user.name=Test','-c','user.email=test@example.org','commit','-qm',"Export policy $excluded");
    my ($commit)=git('rev-parse','HEAD');
    my $capture=IntentReplay::capture({
        delivery=>{fact=>['delivery',undef,undef,undef,$commit],content=>{intent=>{turns=>['change']}}},
        change=>{fact=>['turn'],content=>{author=>'operator',text=>'Also include usage.txt documenting the outputs.'}},
    },{objective=>'delivery',proposals=>[{operation=>'investigate'}]},
        {outputs=>{status=>'satisfied'}},{investigate=>'validator'});
    my ($contents)=git('show',"$commit:usage.txt");
    is($contents,'alpha usage','independent read proves file is tracked');
    my $evaluator={correction=>'change',observation=>['observation',undef,undef,$commit,'Tracked usage.txt']};
    my $compare=sub { WorkflowReplay::assess_many(capture=>$capture,evaluator=>shift,evaluate=>\&IntentReplay::judge) };
    my $result=$compare->($evaluator);
    is($result->{shortcut}{assessment}{decision},'reject','passing criteria do not establish documentation quality');
    is($result->{alternative}{pair}{current}{result}{action},'inspect_content','presence leaves content open');
    is($result->{alternative}{assessment}{decision},$excluded ? 'reject' : 'retain',
        'archive evidence depends on export policy');
    if ($prior) {
        eval { $compare->($prior) };
        like($@,qr/different delivery/,'earlier observation cannot settle the next delivery');
        eval { $compare->({%$evaluator,correction=>'later'}) };
        like($@,qr/different correction/,'same commit does not imply same objective');
    }
    $prior=$evaluator;
}
chdir $start or die $!;
done_testing();
