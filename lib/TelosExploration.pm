package TelosExploration;
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use TelosInterview ();
use TelosObligations ();
use TelosWork ();

my $json = JSON::PP->new->canonical;

sub text_field {
    my ($obj,$field) = @_;
    my $value = $obj->{$field};
    die "Expected nonempty text for $field\n"
        unless TelosObligations::text($value) && $json->encode($value) =~ /^"/;
    return $value;
}

# Only the proposal is supplied by the executor. The Project, original
# brief and visit identity come from the pinned interview, even on retry.
sub derive {
    my ($instance,$visit,$proposal) = @_;
    my $base = $instance->{refs};
    die "Explore requires an unpublished Project draft\n"
        unless defined $base->{draft_id} && defined $base->{project_id} && !defined $base->{spec_id};
    my $scope = TelosObligations::project();
    my $root = TelosObligations::read_rows("SELECT project_id,spec_id FROM project_specifications WHERE scope=$scope")->[0];
    die "Exploration belongs to another Project draft\n" unless $root
        && $root->{project_id} eq $base->{project_id} && $root->{spec_id} eq $base->{draft_id};
    die "Expected draft, assumptions, instructions and criteria for exploration\n"
        unless ref($proposal) eq 'HASH' && keys(%$proposal)==(exists $proposal->{mode} ? 5 : 4);
    my $mode = exists $proposal->{mode} ? text_field($proposal,'mode') : 'feedback';
    die "Expected feedback or research mode\n" unless $mode =~ /\A(?:feedback|research)\z/;
    text_field($proposal,$_) for qw(draft assumptions instructions criteria);
    my $snapshot = {map { $_=>text_field($base,$_) } qw(project_id draft_id title brief)};
    @$snapshot{qw(draft assumptions)} = @$proposal{qw(draft assumptions)};
    my $ref = "telos:draft:$base->{draft_id}:" . TelosObligations::digest($snapshot);
    require Actualization;
    my $id = Actualization::identifier('exploration',$instance->{id},0+$visit);
    return {version=>1,kind=>'exploration',mode=>$mode,draft_ref=>$ref,snapshot=>$snapshot,
        interview=>$instance->{id},visit=>0+$visit,requested_work=>"telos:work:$id:1",
        instructions=>$proposal->{instructions},criteria=>$proposal->{criteria}};
}

sub interpret {
    my ($instance,$refs) = @_;
    my $request = derive($instance,$instance->{sequence},$json->decode($refs->{request}//''));
    %$refs = (request=>$json->encode($request),mode=>$request->{mode},requested_work=>$request->{requested_work},
        candidate=>'sha256:' . TelosObligations::digest($request));
}

# Reconstruct the proposal from the interview that entered this handoff.
# A later publication must not prevent recovery of a recorded draft visit.
sub record {
    my ($intent,$apply) = @_;
    my ($flow) = TelosInterview::rows('workflow','instance','show','--id',$intent->{instance});
    my $origin = $flow->{predecessor} or die "Missing interview handoff\n";
    my ($source) = TelosInterview::rows('workflow','instance','show','--id',$origin->{instance});
    my $raw = $intent->{inputs}{request};
    my $request = $json->decode($raw);
    my $snapshot = $request->{snapshot};
    my $checked = derive($source,$origin->{sequence}-1,{
        mode=>$request->{mode},draft=>$snapshot->{draft},assumptions=>$snapshot->{assumptions},
        instructions=>$request->{instructions},criteria=>$request->{criteria}});
    die "Exploration differs from the interview handoff\n"
        unless $json->encode($checked) eq $raw && $flow->{refs}{request} eq $raw
            && $flow->{refs}{requested_work} eq $checked->{requested_work}
            && $intent->{candidate} eq 'sha256:' . TelosObligations::digest($checked);
    my ($id) = $checked->{requested_work} =~ /\Atelos:work:([^:]+):1\z/;
    return TelosWork::persist($intent,$apply,$id,$snapshot->{draft_id},undef,$checked,$snapshot);
}

# Feedback binds to the displayed bytes, including the assumptions behind
# this particular experiment. Never take a subject or Work ID from output.
sub preview {
    my ($instance,$refs,$data) = @_;
    my $initial = $instance->{refs};
    my $request = $json->decode($initial->{request});
    my ($record) = grep { defined $_->{refs}{release} } reverse @{$data->{history}};
    die "Missing recorded exploratory Work\n" unless $record
        && $record->{refs}{release} eq $initial->{requested_work}
        && $record->{refs}{candidate} eq 'sha256:' . TelosObligations::digest($request);
    my ($work) = TelosInterview::rows('telos','resolve','--ref',$initial->{requested_work});
    die "The recorded Work does not match the exploratory draft\n" unless $work
        && $work->{draft_ref} eq $request->{draft_ref}
        && $json->encode($work->{work_request}) eq $initial->{request};
    my $sample = text_field($refs,'sample');
    my $assumptions = $request->{snapshot}{assumptions};
    my $preview = "## Provisional assumptions\n\n$assumptions\n\n## Exploration\n\n$sample";
    %$refs = (sample=>$sample,preview=>$preview,subject=>'sha256:' . sha256_hex(encode_utf8($preview)));
}

1;
