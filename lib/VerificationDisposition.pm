package VerificationDisposition;
use strict;
use warnings;
use TelosIntent ();
use TelosObligations ();

# Only an admission can identify the interview. Never take that identity
# from accumulated executor refs or search for the latest conversation.
sub candidate_context {
    my (undef,$project,$initial,$data) = @_;
    my $intent = {status=>'unavailable',turns=>[]};
    if ($initial->{admission}) {
        my $fact = ['delivery',@$initial{qw(spec_id spec_revision target)}];
        my $entry = TelosIntent::approved($project,{subject=>$fact})->{subject};
        $intent = $entry if $entry && $entry->{admission} eq $initial->{admission};
    }

    return {intent=>$intent};
}

sub context {
    my $data = $_[3];
    # Bound automatic attempts and questions by the immutable candidate.
    # A permission response can explicitly request another check.
    my %outcomes = %{$data->{outcomes}};
    my $candidate = $data->{refs}{candidate};
    for my $edge (@{$data->{history} // die "Verification requires visit history\n"}) {
        next unless ($edge->{refs}{candidate}//'') eq $candidate;
        delete @outcomes{qw(investigate infer)} if $edge->{name} =~ /\A(?:investigate|infer)\z/;
        delete $outcomes{tradeoff} if $edge->{name} eq 'tradeoff';
    }
    $data->{outcomes} = \%outcomes;
    return candidate_context(@_);
}

sub check_candidate {
    my ($instance,$refs,$data) = @_;
    my $outcome = $data->{result}{outcome};
    my $required = $data->{result_contract}{$outcome} or die "Unavailable verification outcome\n";
    my %allowed = map { $_=>1 } (@$required,'workspace_revision');
    die "Unexpected verification reference\n" if grep { !$allowed{$_} } keys %$refs;
    die "Incomplete verification disposition\n" if grep { !TelosObligations::text($refs->{$_}) } @$required;
    die "Verification disposition changed candidate\n" unless defined($refs->{candidate})
        && defined($data->{refs}{candidate}) && $refs->{candidate} eq $data->{refs}{candidate};
}

sub check {
    check_candidate(@_);
    my (undef,$refs,$data) = @_;
    my $outcome = $data->{result}{outcome};
    die "Tradeoff requires distinct options\n" if $outcome eq 'tradeoff' && $refs->{first} eq $refs->{second};
}

1;
