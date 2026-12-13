package GitPublication;
use strict;
use warnings;

sub present {
    my ($intent,$head) = @_;
    my $candidate = $intent->{candidate};
    return {state=>'present',result=>{outcome=>'integrated',refs=>{
        candidate=>$candidate,integrated_commit=>$candidate,target_revision=>$head,
        verification=>$intent->{verification}}}};
}

# capture returns the raw wait status. Only a normal exit of 1 means
# "no" for symbolic-ref -q and merge-base --is-ancestor.
sub predicate {
    my ($capture,@args) = @_;
    my ($ok,undef,$status) = $capture->('git',@args);
    return 1 if $ok;
    return 0 if defined($status) && $status == (1 << 8);
    return undef;
}

sub observe {
    my ($intent,$capture) = @_;
    my ($ref,$expected,$candidate) = @$intent{qw(ref expected candidate)};
    my $symbolic = predicate($capture,'symbolic-ref','-q',$ref);
    return {state=>'unknown',reason=>'Cannot inspect integration target'} unless defined $symbolic;
    return {state=>'conflict',reason=>'Integration target must be a direct branch ref'} if $symbolic;

    my ($ok,$head) = $capture->('git','rev-parse','--verify',$ref);
    chomp $head;
    return {state=>'unknown',reason=>'Cannot read integration target'}
        unless $ok && $head =~ /\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/;
    my $landed = predicate($capture,'merge-base','--is-ancestor',$candidate,$head);
    return {state=>'unknown',reason=>'Cannot verify candidate ancestry'} unless defined $landed;
    return present($intent,$head) if $landed;
    return {state=>'conflict',reason=>"Integration target moved to $head"} unless $head eq $expected;

    my $forward = predicate($capture,'merge-base','--is-ancestor',$head,$candidate);
    return {state=>'unknown',reason=>'Cannot verify fast-forward ancestry'} unless defined $forward;
    return {state=>'conflict',reason=>"Integration requires a fresh candidate based on $expected"} unless $forward;
    my ($listed,$trees) = $capture->('git','worktree','list','--porcelain');
    return {state=>'unknown',reason=>'Cannot read worktrees'} unless $listed;
    return {state=>'conflict',reason=>'Integration target is checked out'} if $trees =~ /^branch \Q$ref\E$/m;
    return {state=>'absent'};
}

sub apply {
    my ($intent,$capture,$objection) = @_;
    my $before = observe($intent,$capture);
    return $before unless $before->{state} eq 'absent';
    # Reconcile a landed write before applying policy to a new one.
    if ($objection) {
        my $reason = $objection->($intent);
        return {state=>'conflict',reason=>$reason} if defined $reason;
    }
    my ($updated) = $capture->('git','update-ref','--no-deref',@$intent{qw(ref candidate expected)});
    return present($intent,$intent->{candidate}) if $updated;

    # A missing acknowledgement can follow a committed write. Only positive
    # evidence resolves it here. Never release a reservation on a failed write.
    my $after = observe($intent,$capture);
    return {%$after,reconciled=>1} if $after->{state} eq 'present';
    return {state=>'unknown',reason=>'Unable to update integration target'};
}

1;
