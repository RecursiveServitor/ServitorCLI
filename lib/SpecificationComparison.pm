package SpecificationComparison;
use strict;
use warnings;
use Exporter 'import';
use TelosAuthority ();
use TelosContracts ();

our @EXPORT_OK = qw(record_changes contract_changes);

# Record lists are keyed by stable IDs. Contract references are already
# sorted at publication, while Project decisions can change order.
sub record_changes {
    my ($kind,$old,$new,$values) = @_;
    my @changes;
    my %before = map { $_->{id}=>$_ } @{$old};
    my %after = map { $_->{id}=>$_ } @{$new};
    my %ids = (%before,%after);
    for my $id (sort keys %ids) {
        my ($a,$b) = ($before{$id},$after{$id});
        my $item = {kind=>$kind,id=>$id};
        @$item{qw(before after)} = ($a,$b) if $values;
        if (!$a || !$b) {
            push @changes,{%$item,change=>$a ? 'removed' : 'added'};
            next;
        }
        my @fields = grep { $a->{$_} ne $b->{$_} } sort keys %$a;
        push @changes,{%$item,change=>'changed',fields=>\@fields} if @fields;
    }
    my @from = map { $_->{id} } grep { $after{$_->{id}} } @{$old};
    my @to = map { $_->{id} } grep { $before{$_->{id}} } @{$new};
    if (join(' ',@from) ne join(' ',@to)) {
        push @changes,{kind=>$kind,change=>'reordered',$values ? (before=>\@from,after=>\@to) : ()};
    }
    return @changes;
}

# Describe only the direct edits that advanced this contract's revision.
# Resolve each choice against its own publication, even for an unchanged ID.
sub contract_changes {
    my ($old,$new,$before,$after) = @_;
    my @changes;
    push @changes,{kind=>'operator',change=>'changed'} if $old->{operator} ne $new->{operator};
    push @changes,record_changes('dependency',
        [map { +{id=>$_} } @{$old->{depends_on}}], [map { +{id=>$_} } @{$new->{depends_on}}]);
    push @changes,record_changes('technical',
        [map { $before->{$_} } @{$old->{technical}}], [map { $after->{$_} } @{$new->{technical}}]);
    return \@changes;
}

sub parts {
    my ($doc) = @_;
    my $graph = $doc->{contracts} // TelosContracts::empty();
    my $authority = $doc->{authority} // TelosAuthority::empty();
    my $prose = TelosContracts::project_prose($doc->{body},$graph,$authority);
    die "Published text disagrees with specification metadata\n" unless defined $prose;
    return {prose=>$prose,authority=>$authority,choices=>TelosContracts::choices($authority),
        active=>{map { $_->{id}=>$_ } @{$graph->{entities}}},
        retired=>{map { $_=>1 } @{$graph->{retired}}}};
}

# Compare the two endpoints directly, including a discussion several
# publications behind. A revision can advance and return to its old terms.
sub compare {
    my ($source,$current) = @_;
    die "Cannot compare different Project specifications\n"
        unless $source->{project_id} eq $current->{project_id} && $source->{spec_id} eq $current->{spec_id};
    die "Cannot compare an older target or conflicting copies of the same revision\n"
        if $current->{revision} < $source->{revision}
            || ($current->{revision} == $source->{revision} && ($source->{digest}//'') ne ($current->{digest}//''));
    my ($old,$new) = map { parts($_) } ($source,$current);
    my $changes = {
        decisions=>[record_changes('decision',$old->{authority}{decisions},$new->{authority}{decisions},1)],
        technical=>[record_changes('technical',$old->{authority}{technical},$new->{authority}{technical},1)],
        contracts=>[],
    };
    $changes->{narrative} = {before=>$old->{prose},after=>$new->{prose}} if $old->{prose} ne $new->{prose};
    die "Inconsistent contract retirement history\n"
        if grep { !$new->{retired}{$_} } keys %{$old->{retired}};
    my %ids = (%{$old->{active}},%{$new->{active}},%{$new->{retired}});
    for my $id (sort keys %ids) {
        next if $old->{retired}{$id};
        my ($a,$b) = map { $_->{active}{$id} } ($old,$new);
        my $entry = {id=>$id,before=>$a,after=>$b};
        if (!$b) {
            # No earlier entry means the contract was introduced and then
            # retired between these two revisions.
            die "Missing retirement for contract '$id'\n" unless $new->{retired}{$id};
            $entry->{change} = 'retired';
        } elsif (!$a) {
            $entry->{change} = 'added';
        } else {
            my $edits = contract_changes($a,$b,$old->{choices},$new->{choices});
            die "Inconsistent history for contract '$id'\n" if $a->{kind} ne $b->{kind}
                || $a->{revision} > $b->{revision} || ($a->{revision} == $b->{revision} && @$edits);
            next if $a->{revision} == $b->{revision};
            $entry->{change} = @$edits ? 'changed' : 'revision_only';
            $entry->{edits} = $edits;
        }
        push @{$changes->{contracts}},$entry;
    }
    return $changes;
}

sub publications {
    my ($from,$to) = @_;
    return {
        project_id=>$from->{project_id},spec_id=>$from->{spec_id},title=>$to->{title},
        from_revision=>$from->{revision},from_digest=>$from->{digest},
        to_revision=>$to->{revision},to_digest=>$to->{digest},
        changes=>compare($from,$to),
    };
}

1;
