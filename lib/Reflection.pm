package Reflection;
use strict;
use warnings;
use JSON::PP ();
use TelosObligations ();
use Quiescence ();
use TelosIntent ();
use StateDB ();
use Digest::SHA qw(sha256_hex);

my $json = JSON::PP->new->canonical->utf8;

# Only applied, interpreted transitions are published as dispositions.
sub records {
    my ($db,$project,$latest) = @_;
    return () unless -f $db && @{StateDB::query($db,"SELECT 1 FROM sqlite_master WHERE name='actions'",1)};
    my $tail = $latest ? ' LIMIT 1' : '';
    my $records = StateDB::query($db,"SELECT a.id AS action,a.instance,
        json_extract(a.data,'\$.refs.snapshot') AS snapshot,
        json_extract(a.data,'\$.result.refs.assessment') AS assessment
        FROM actions a WHERE a.project=$project AND a.state='applied'
        AND EXISTS (SELECT 1 FROM json_each(a.data,'\$.result_interpreters') i
            WHERE i.key=json_extract(a.data,'\$.result.outcome') AND i.value='reflection.v1')
        ORDER BY a.rowid DESC$tail",1);
    $_->{assessment} = JSON::PP->new->decode($_->{assessment}) for @$records;
    return @$records;
}

# A delivery owns the approval boundary. Link the matching spec revision
# to that delivery and give individual turns stable, citable identities.
sub bind_intent {
    my ($project,$facts) = @_;
    my (%deliveries,%by_revision);
    for my $id (keys %$facts) {
        my $f = $facts->{$id}{fact};
        next unless $f->[0] eq 'delivery';
        $deliveries{$id} = $f;
        $by_revision{$f->[1]}{$f->[2]} = $id;
    }
    my $approved = TelosIntent::approved($project,\%deliveries);
    for my $id (keys %deliveries) {
        my $intent = $approved->{$id} // {status=>'unavailable',turns=>[]};
        my @ids;
        for my $turn (@{$intent->{turns}}) {
            my $fact = ['intent',@{$deliveries{$id}}[1,2],$intent->{admission},$turn->{sequence},$turn->{kind}];
            my $key = fact_id($fact);
            die "Ambiguous intent fact\n" if exists $facts->{$key};
            $facts->{$key} = {fact=>$fact,content=>$turn};
            push @ids,$key;
        }
        $facts->{$id}{content}{intent} = {%$intent,turns=>\@ids};
    }
    for my $entry (values %$facts) {
        my ($type,$spec,$rev) = @{$entry->{fact}};
        next unless $type eq 'spec';
        my $id = $by_revision{$spec}{$rev};
        $entry->{content}{intent} = $id
            ? {status=>$facts->{$id}{content}{intent}{status},delivery=>$id}
            : {status=>'unavailable'};
    }
}

sub fact_id { 'f'.substr(sha256_hex($json->encode($_[0])),0,24) }

# The provider receives only pinned facts and exact immutable revisions.
# Previous judgments are context, never evidence for a new judgment.
sub context {
    my ($db,$project,$refs) = @_;
    my $snapshot = Quiescence::snapshot($db,$project,$refs->{snapshot});
    die "Snapshot basis mismatch\n" unless $refs->{snapshot} eq 'snapshot:'.($refs->{basis}//'');
    my (%facts,%lookup);
    for my $fact (@{$snapshot->{facts}}) {
        # A previous disposition may refer to a fact in a different position.
        my $id = fact_id($fact);
        die "Ambiguous snapshot fact\n" if exists $facts{$id};
        $facts{$id} = {fact=>$fact};
        $lookup{$id} = $fact if $fact->[0] =~ /\A(?:spec|work|obligation)\z/;
    }
    if (keys %lookup) {
        my $keys = TelosObligations::quote($json->encode(\%lookup));
        my $rows = TelosObligations::read_rows("WITH pinned AS (
            SELECT key,value,json_extract(value,'\$[0]') AS kind,json_extract(value,'\$[1]') AS id,
                json_extract(value,'\$[2]') AS rev FROM json_each($keys))
            SELECT p.key,json_object('body',r.body) AS content FROM pinned p
            JOIN spec_revisions r ON r.spec_id=p.id AND r.revision=p.rev
            JOIN specs s ON s.id=p.id WHERE p.kind='spec' AND s.project=$project
            UNION ALL SELECT p.key,json_object('instructions',w.instructions,'criteria',w.criteria)
            FROM pinned p JOIN telos_work w ON w.id=p.id AND w.revision=p.rev
            WHERE p.kind='work' AND w.project=$project
            UNION ALL SELECT p.key,json_object('criterion',o.criterion,'scope',o.scope)
            FROM pinned p JOIN obligations o ON o.spec=p.id AND o.revision=p.rev
                AND o.obligation=json_extract(p.value,'\$[3]') AND o.fingerprint=json_extract(p.value,'\$[4]')
            WHERE p.kind='obligation' AND o.project=$project");
        die "Missing pinned revision\n" unless @$rows == keys %lookup;
        $facts{$_->{key}}{content} = JSON::PP->new->decode($_->{content}) for @$rows;
    }
    bind_intent($project,\%facts);
    my ($previous) = records($db,$project,1);
    return {facts=>\%facts,targets=>$snapshot->{targets},previous=>$previous};
}

sub fields {
    my ($object,@names) = @_;
    die "Invalid assessment fields (expected @names)\n"
        unless ref($object) eq 'HASH' && keys(%$object) == @names && !grep { !exists $object->{$_} } @names;
}

sub string {
    my ($value) = @_;
    die "Expected nonempty assessment text\n" unless TelosObligations::text($value)
        && JSON::PP->new->allow_nonref->encode($value) =~ /^"/;
    return $value;
}

sub list {
    my ($values,$min) = @_;
    die "Invalid assessment list\n" unless ref($values) eq 'ARRAY' && @$values >= $min;
    return @$values;
}

sub references {
    my ($facts,$values,$min) = @_;
    my %seen;
    for my $id (list($values,$min)) {
        die "Unknown or repeated assessment reference\n"
            unless exists $facts->{string($id)} && !$seen{$id}++;
    }
}

my %details = (
    investigate=>[qw(gap observation)],
    repair=>[qw(failure change)],
    replan=>[qw(failure change)],
    improve=>[qw(change evaluation)],
    ask=>[qw(conflict precedence options)],
);

sub check_observation {
    my ($instance,$refs) = @_;
    fields($refs,qw(source report verdict));
    string($refs->{report});
    die "Invalid observation verdict\n" unless string($refs->{verdict}) =~ /\A(?:pass|fail|inconclusive)\z/;
    my $request = JSON::PP->new->decode($instance->{refs}{inquiry});
    my $source = string($refs->{source});
    my @targets = values %{$request->{targets}};
    die "Observation cites a different target\n" if @targets && !grep { $_ eq $source } @targets;
}

sub check {
    my ($instance,$refs,$data) = @_;
    fields($refs,'assessment');
    my $a = JSON::PP->new->decode(string($refs->{assessment}));
    fields($a,qw(version basis dispositions));
    my $basis = $instance->{refs}{basis};
    die "Wrong assessment version or basis\n" unless JSON::PP->new->allow_nonref->encode($a->{version}) eq '1'
        && defined($basis) && string($a->{basis}) eq $basis && $instance->{refs}{snapshot} eq "snapshot:$basis";
    my $facts = $data->{reflection}{facts} // die "Missing assessment context\n";
    my (%subjects,%keys);
    for my $d (list($a->{dispositions},1)) {
        fields($d,qw(objective evidence rationale assumptions uncertainty reconsider proposals));
        my $subject = string($d->{objective});
        die "Unknown or repeated objective\n" unless exists $facts->{$subject} && !$subjects{$subject}++;
        string($d->{$_}) for qw(rationale reconsider);
        references($facts,$d->{evidence},0);
        for my $field (qw(assumptions uncertainty)) {
            string($_) for list($d->{$field},0);
        }
        for my $p (list($d->{proposals},0)) {
            my $op = ref($p) eq 'HASH' && $p->{operation};
            my $extra = $details{string($op)} // die "Unsupported recommendation\n";
            fields($p,qw(operation key inputs benefit),@$extra);
            die "Duplicate or invalid recommendation key\n"
                unless TelosObligations::token(string($p->{key})) && !$keys{$p->{key}}++;
            references($facts,$p->{inputs},1);
            string($p->{benefit});
            string($p->{$_}) for grep { $_ ne 'options' } @$extra;
            if ($op eq 'ask') {
                my %options;
                for my $option (list($p->{options},2)) {
                    fields($option,qw(choice consequence));
                    die "Repeated option\n" if $options{string($option->{choice})}++;
                    string($option->{consequence});
                }
            }
        }
    }
    return $a;
}

1;
