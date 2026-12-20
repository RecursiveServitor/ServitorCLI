package TelosTechnical;
use strict;
use warnings;
use JSON::PP;
use Runs ();
use StateDB ();
use TelosAuthority ();
use TelosContracts ();
use TelosInterview ();
use TelosObligations ();

my $json = JSON::PP->new->canonical;

# Narrow by construction. Rebuild the only permitted amendment from the
# publication and compare the entire proposal, including graph revisions.
sub change {
    my ($base,$initial,$topic) = @_;
    TelosContracts::key($topic);
    die "Use review for the amendment accompanying independent Work\n"
        if defined $initial->{parallel_request};
    die "Use review for operator feedback or a different Project narrative\n"
        if defined $initial->{previous_draft} || defined $initial->{feedback}
            || !defined $initial->{base_body} || $initial->{base_body} ne $base->{spec_body};
    my $prior = TelosAuthority::parse($base->{authority});
    my $graph = $json->decode($base->{contracts});
    die "Technical revision differs from its pinned base\n"
        unless $json->encode(TelosAuthority::parse($initial->{base_authority})) eq $json->encode($prior)
            && $json->encode($json->decode($initial->{base_contracts})) eq $json->encode($graph);
    die "Use review unless this topic was explicitly delegated\n"
        unless grep { $_->{id} eq $topic && $_->{kind} eq 'delegated' } @{$prior->{decisions}};
    my @owners = grep { grep { $_ eq $topic } @{$_->{technical}} } @{$graph->{entities}};
    die "The technical choice must belong to exactly one System\n"
        unless @owners == 1 && $owners[0]{kind} eq 'system';
    my $authority = TelosAuthority::parse($initial->{authority},$prior);
    my $choices = TelosContracts::choices($authority);
    my $replacement = $choices->{$topic} or die "Missing delegated choice\n";
    my $original = TelosContracts::choices($prior)->{$topic};
    die "No change to the delegated choice\n" if $json->encode($original) eq $json->encode($replacement);
    my $expected = {%$prior,technical=>[map { $_->{id} eq $topic ? $replacement : $_ } @{$prior->{technical}}]};
    die "Use review for changes outside the delegated choice\n"
        unless $json->encode($authority) eq $json->encode($expected);
    my $contracts = TelosContracts::snapshot($initial->{contracts},$authority,$graph,$prior,1);
    ++$owners[0]{revision};
    die "Use review for changes to contracts or dependencies\n"
        unless $json->encode($contracts) eq $json->encode($graph);
    my $digest = TelosObligations::digest({base=>$base->{spec},approval=>$base->{approval},
        body=>$base->{spec_body},authority=>$authority,contracts=>$contracts});
    return {candidate=>"sha256:$digest",topic=>$topic,authority=>$authority,contracts=>$contracts,
        body=>$base->{spec_body},approval=>$base->{approval}};
}

# The approval is a fact of the Project's publication, never an executor ref.
sub proposal {
    my ($initial,$topic) = @_;
    require TelosWork;
    my $base = TelosWork::publication(@$initial{qw(spec_id base_revision)});
    return change($base,$initial,$topic);
}

sub interpret {
    my ($instance,$refs) = @_;
    die "Use review after a correction or an operator decision\n" unless $instance->{sequence} == 0;
    die "Return only the delegated topic ID\n" unless keys(%$refs) == 1 && exists $refs->{topic};
    my $initial = $instance->{refs};
    my $change = proposal($initial,$refs->{topic});
    die "Use review for a publication with separate obligations\n"
        if @{TelosObligations::definitions(@$initial{qw(spec_id base_revision)})};
    $refs->{candidate} = $change->{candidate};
}

# Recheck the workflow handoff independently of the effect's input bindings.
# Reading the original transition also works after a lost acknowledgement.
sub from_visit {
    my ($instance,$visit,$spec,$revision,$candidate) = @_;
    my ($origin) = TelosInterview::rows('workflow','instance','show','--id',$instance);
    my $initial = $origin->{refs};
    die "Technical revision requires the original Spec handoff\n"
        unless $visit == 1 && ($initial->{spec_id}//'') eq $spec && ($initial->{base_revision}//'') eq $revision;
    my ($edge) = TelosInterview::rows('workflow','transition','history','--id',$instance);
    die "Missing technical revision proposal\n"
        unless $edge && $edge->{sequence} == $visit && ($edge->{refs}{candidate}//'') eq $candidate;
    # A hand-written transition or a different interpreter cannot elect
    # itself to carry an approval, even with a matching digest.
    my $project = TelosObligations::project();
    my $source = TelosObligations::quote($instance);
    my ($action) = @{StateDB::query("$Runs::dir/servitor.sqlite3",
        "SELECT id,data FROM actions WHERE project=$project AND instance=$source AND sequence=0 AND state='applied'",1)};
    my $data = $action ? $json->decode($action->{data}) : undef;
    die "Missing configured technical revision action\n" unless $data && $action->{id} eq $edge->{operation_id}
        && ($data->{result_interpreters}{$data->{result}{outcome}} // '') eq 'telos.revise-technical.v1'
        && ($data->{result}{refs}{candidate} // '') eq $candidate
        && ($data->{result}{refs}{topic} // '') eq ($edge->{refs}{topic} // '');
    my $change = proposal($initial,$edge->{refs}{topic});
    die "Technical proposal changed\n" unless $change->{candidate} eq $candidate;
    return $change;
}

1;
