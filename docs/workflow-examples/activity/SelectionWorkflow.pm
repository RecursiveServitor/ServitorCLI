package SelectionWorkflow;
use strict;
use warnings;
use Project;
use JSON::PP;
use File::Copy qw(copy);
use Cwd qw(abs_path);

sub prepare {
    my ($source,$selector) = @_;
    save_bytes('.servitor/selector',$selector // 'offline replay');
    mkdir ".servitor/$_" or die $! for qw(attempts providers refusals);
    for my $file (qw(Invocation.pm select-stage select-effect verify-selection Selector.pm Selection.pm Timeline.pm
            Reference.pm Isolated.pm selection-receipt.json)) {
        copy("$source/$file",$file) or die $!;
    }
    copy("$source/recover",'.servitor/providers/selection-recovery') or die $!;
    chmod(0700,qw(select-stage select-effect verify-selection .servitor/providers/selection-recovery)) == 4 or die $!;
}

sub install {
    prepare(@_);
    my $executor = {executor=>'select-stage',recovery=>{verify=>abs_path('verify-selection')}};
    my $effect = {effect=>{target=>'selection',adapter=>'select-effect'}};
    my @edges = (
        [qw(choose apply proposed candidate)],
        [qw(apply reconsider recorded candidate release)],
        [qw(reconsider update revised candidate)],
        [qw(update followup updated candidate release)],
        [qw(followup done observed report)],
        [qw(reconsider review first_conflict report)],
        [qw(followup review second_conflict report)],
    );
    my $workflow = {version=>1,id=>'selection',definition=>{
        initial=>'choose',states=>[qw(choose apply reconsider update followup done review)],
        terminal=>[qw(done review)],transitions=>[map {
            my ($from,$to,$name,@requires) = @$_;
            {from=>$from,to=>$to,name=>$name,requires=>\@requires}
        } @edges]},policy=>{states=>{
            choose=>{%$executor,outcomes=>{selected=>'proposed'}},
            apply=>{%$effect,outcomes=>{published=>'recorded'}},
            reconsider=>{%$executor,outcomes=>{selected=>'revised',review=>'first_conflict'}},
            update=>{%$effect,outcomes=>{published=>'updated'}},
            followup=>{%$executor,outcomes=>{file=>'observed',review=>'second_conflict'}},
        }}};
    save_bytes('selection.json',encode_json($workflow));
    save_bytes('.servitor/workflows.json',encode_json({version=>1,recovery=>{provider=>'selection-recovery'},
        entry_points=>{brief=>'selection'},workflows=>{selection=>'selection.json',evaluation=>'evaluation.json'}}));
}
1;
