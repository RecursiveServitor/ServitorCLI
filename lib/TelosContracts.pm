package TelosContracts;
use strict;
use warnings;
use utf8;
use JSON::PP;
use TelosAuthority ();
use TelosObligations ();

my $json = JSON::PP->new->canonical;
sub empty { +{version=>1,entities=>[],retired=>[]} }
sub serialize { $json->encode($_[0]) }

sub key {
    my ($id) = @_;
    die "Invalid contract or choice ID\n" unless defined($id) && !ref($id)
        && $id =~ /\A[a-z][a-z0-9._-]{0,99}\z/;
    return $id;
}

sub ids {
    my ($list,$field) = @_;
    die "Expected an array for $field\n" unless ref($list) eq 'ARRAY';
    my %seen;
    for my $value (@$list) {
        key($value);
        die "Duplicate $field ID '$value'\n" if $seen{$value}++;
    }
    return [sort keys %seen];
}

sub choices {
    my ($authority) = @_;
    return {map { $_->{id}=>$_ } @{$authority->{technical}}};
}

# The entity's revision covers its own contract, outgoing links and the
# choices it cites. Targets resolve at the enclosing Project revision.
sub content {
    my ($entry,$choices) = @_;
    my %body = %$entry;
    delete $body{revision};
    $body{technical} = [map { $choices->{$_} } @{$entry->{technical}}];
    return serialize(\%body);
}

sub snapshot {
    my ($text,$authority,$base,$prior_authority,$published) = @_;
    die "Missing contracts record\n" unless defined $text && !ref $text;
    my $graph = $json->decode($text);
    die "Expected version 1 contracts with entities and retired IDs\n"
        unless ref($graph) eq 'HASH' && keys(%$graph)==3 && serialize($graph->{version}) eq '1'
            && ref($graph->{entities}) eq 'ARRAY' && ref($graph->{retired}) eq 'ARRAY';
    my $choices = choices($authority);
    my $prior = choices($prior_authority);
    my %old = map { $_->{id}=>$_ } @{$base->{entities}};
    my %gone = map { $_=>1 } @{$base->{retired}};
    my $retired = ids($graph->{retired},'retired');
    my %removed = map { $_=>1 } @$retired;
    for my $id (@$retired) {
        die "Unknown retired contract '$id'\n" unless $old{$id} || $gone{$id};
    }
    die "Retired IDs must be preserved\n" if grep { !$removed{$_} } keys %gone;
    my %active;
    for my $row (@{$graph->{entities}}) {
        die "Invalid contract fields\n" unless ref($row) eq 'HASH' && keys(%$row)==($published ? 6 : 5);
        my $id = key($row->{id});
        die "Reserved Project ID\n" if $id eq 'project';
        die "Repeated or retired contract '$id'\n" if exists $active{$id} || $removed{$id};
        die "Expected system or feature for '$id'\n" unless ($row->{kind}//'') =~ /\A(?:system|feature)\z/;
        die "Cannot change contract kind for '$id'\n" if $old{$id} && $old{$id}{kind} ne $row->{kind};
        my $operator = $row->{operator};
        die "Expected operator text for '$id'\n" unless defined($operator) && !ref($operator)
            && serialize($operator) =~ /^"/ && $operator !~ /(?!\n)[\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]/;
        my $deps = ids($row->{depends_on},"$id dependency");
        my $tech = ids($row->{technical},"$id technical choice");
        die "Contract '$id' needs operator text or technical choices\n" unless $operator =~ /\S/ || @$tech;
        for my $choice (@$tech) {
            die "Unknown technical choice '$choice' in '$id'\n" unless $choices->{$choice};
        }
        my $entry = {id=>$id,kind=>$row->{kind},operator=>$operator,technical=>$tech,depends_on=>$deps};
        my $rev = $old{$id} ? $old{$id}{revision} : 0;
        ++$rev unless $old{$id} && content($entry,$choices) eq content($old{$id},$prior);
        die "Incorrect revision for '$id'\n" if $published && serialize($row->{revision}) ne "$rev";
        $active{$id} = {%$entry,revision=>$rev};
    }
    for my $id (sort keys %old) {
        die "Missing contract '$id'. Preserve or explicitly retire it.\n" unless $active{$id} || $removed{$id};
    }
    for my $id (sort keys %active) {
        for my $dep (@{$active{$id}{depends_on}}) {
            die "Contract '$id' depends on itself\n" if $dep eq $id;
            die "Unknown dependency '$dep' in '$id'\n" unless $active{$dep};
        }
    }
    return {version=>1,entities=>[map { $active{$_} } sort keys %active],retired=>$retired};
}

sub from_inputs {
    my ($initial,$text,$authority,$published) = @_;
    my $base = defined $initial->{base_contracts} ? $json->decode($initial->{base_contracts}) : empty();
    my $prior = defined $initial->{base_authority} ? TelosAuthority::parse($initial->{base_authority}) : TelosAuthority::empty();
    return snapshot($text,$authority,$base,$prior,$published);
}

# Project policy chooses either one combined assessment or a separate
# decomposition visit with authority pinned by the preceding interview.
sub check_interpretation {
    my ($instance,$refs) = @_;
    TelosAuthority::check_interpretation($instance,$refs);
    $refs->{contracts} = serialize(from_inputs($instance->{refs},$refs->{contracts},
        TelosAuthority::parse($refs->{authority}),0));
}

sub check_decomposition {
    my ($instance,$refs) = @_;
    my $authority = TelosAuthority::parse($instance->{refs}{authority});
    $refs->{contracts} = serialize(from_inputs($instance->{refs},$refs->{contracts},$authority,0));
}

sub check_technical {
    my ($instance,$refs) = @_;
    TelosAuthority::check_technical($instance,$refs);
    return unless defined $instance->{refs}{contracts};
    my $graph = $json->decode($instance->{refs}{contracts});
    my %effective = map { $_->{id}=>1 } @{$json->decode($refs->{technical})};
    for my $item (@{$graph->{entities}}) {
        for my $id (@{$item->{technical}}) {
            die "Missing technical choice '$id' for '$item->{id}'\n" unless $effective{$id};
        }
    }
}

sub appendix {
    my ($graph) = @_;
    my @lines;
    for my $entity (@{$graph->{entities}}) {
        next unless $entity->{operator} =~ /\S/;
        my $text = $entity->{operator};
        $text =~ s/^/    /mg;
        push @lines, "### " . ucfirst($entity->{kind}) . " $entity->{id}\n\n$text";
    }
    push @lines,'Retired contracts — ' . join(', ',@{$graph->{retired}}) if @{$graph->{retired}};
    return @lines ? "\n\n## Systems and Features\n\n" . join("\n\n",@lines) . "\n" : '';
}

# Remove exactly the appendices generated from this publication. Recover
# the writer's original trailing whitespace without parsing Markdown.
sub project_prose {
    my ($body,$graph,$authority) = @_;
    my $suffix = appendix($graph) . TelosAuthority::appendix($authority);
    return $body unless length $suffix;
    return undef if length($body) < length($suffix) || substr($body,-length($suffix)) ne $suffix;
    return substr($body,0,length($body)-length($suffix));
}

sub reuse_prose {
    my ($instance,$refs) = @_;
    my $initial = $instance->{refs};
    die "Reuse requires a pinned publication and its exact revision\n"
        unless defined $initial->{spec_id} && defined $initial->{base_body}
            && defined $initial->{base_contracts} && defined $initial->{base_authority}
            && defined $initial->{base_revision} && $initial->{base_revision} =~ /\A[1-9][0-9]*\z/
            && ($refs->{reuse_revision}//'') eq $initial->{base_revision};
    die "Return only reuse_revision to reuse Project prose\n" unless keys(%$refs) == 1;
    my $prose = project_prose($initial->{base_body},$json->decode($initial->{base_contracts}),
        TelosAuthority::parse($initial->{base_authority}));
    die "Cannot recover the original Project prose. Propose a complete draft instead.\n"
        unless TelosObligations::text($prose);
    $refs->{draft} = $prose;
    prepare_review($instance,$refs);
}

sub prepare_review {
    my ($instance,$refs) = @_;
    my $initial = $instance->{refs};
    die "Missing contracts for this amendment\n"
        if defined $initial->{base_contracts} && !defined $initial->{contracts};
    if (defined $initial->{contracts}) {
        die "Leave the Systems and Features section to the review workflow\n"
            if ($refs->{draft}//'') =~ /^## Systems and Features\s*$/m;
        die "Missing Project draft\n" unless TelosObligations::text($refs->{draft});
        my $graph = from_inputs($initial,$initial->{contracts},TelosAuthority::parse($initial->{authority}),1);
        $refs->{draft} .= appendix($graph);
    }
    TelosAuthority::prepare_review($instance,$refs);
}

# Use the same revision-specific edges for inspection and brief context.
sub linked_entities {
    my ($graph,$wanted) = @_;
    my (%items,%incoming);
    for my $entity (@{$graph->{entities}}) {
        $items{$entity->{id}} = $entity;
        push @{$incoming{$_}},$entity->{id} for @{$entity->{depends_on}};
    }
    return [] if defined $wanted && !$items{$wanted};
    my @entities;
    for my $id (defined $wanted ? ($wanted) : sort keys %items) {
        my $item = $items{$id};
        push @entities,{%$item,
            depends_on=>[map { +{id=>$_,revision=>$items{$_}{revision}} } @{$item->{depends_on}}],
            required_by=>[map { +{id=>$_,revision=>$items{$_}{revision}} } @{$incoming{$id}//[]}]};
    }
    return \@entities;
}

sub view {
    my ($spec,$wanted) = @_;
    my $graph = $spec->{contracts} // empty();
    my $entities = linked_entities($graph,$wanted);
    die "Unknown contract '$wanted' at this revision\n" if defined $wanted && !@$entities;
    my $choices = choices($spec->{authority} // TelosAuthority::empty());
    for my $item (@$entities) {
        $item->{technical} = [map { $choices->{$_} } @{$item->{technical}}];
    }
    return {spec=>"telos:spec:$spec->{id}:$spec->{revision}",entities=>$entities,retired=>$graph->{retired}};
}

1;
