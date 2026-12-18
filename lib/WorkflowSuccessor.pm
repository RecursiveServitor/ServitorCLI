package WorkflowSuccessor;

use strict;
use warnings;
use WorkflowStore ();
use StateDB ();

# Only named immutable inputs cross a workflow boundary. Selection, edge,
# and the destination input names belong to project policy.
sub validate_stage {
    my ($stage) = @_;
    my $h = $stage->{handoff};
    if (ref($h) eq 'HASH' && exists $h->{targets}) {
        die "Expected a transition and handoff targets\n"
            unless keys(%$stage)==1 && keys(%$h)==2 && ref($h->{targets}) eq 'ARRAY'
                && @{$h->{targets}} >= 2;
        WorkflowStore::name($h->{transition});
        my %seen;
        for my $target (@{$h->{targets}}) {
            die "Invalid handoff target\n" unless ref($target) eq 'HASH'
                && !grep { $_ ne 'selection' && $_ ne 'decision_entry' && $_ ne 'inputs' && $_ ne 'optional_inputs' } keys %$target;
            validate_stage({handoff=>{%$target,transition=>$h->{transition}}});
            die "Duplicate successor selection\n" if $seen{$target->{selection}}++;
        }
        return;
    }
    my %allowed = map { $_=>1 } qw(selection decision_entry transition inputs optional_inputs);
    die "Invalid handoff stage\n" unless keys(%$stage)==1 && ref($h) eq 'HASH'
        && !grep { !$allowed{$_} } keys %$h;
    die "Invalid workflow selection\n" unless defined($h->{selection}) && !ref($h->{selection})
        && $h->{selection} =~ /\A[a-zA-Z0-9][a-zA-Z0-9_.-]{0,99}\z/;
    WorkflowStore::name($h->{transition});
    WorkflowStore::name($h->{decision_entry}) if exists $h->{decision_entry};
    validate_inputs($h);
}

sub validate_inputs {
    my ($h) = @_;
    my %seen;
    for my $field (qw(inputs optional_inputs)) {
        next if $field eq 'optional_inputs' && !exists $h->{$field};
        my $map = $h->{$field};
        die "Expected handoff input bindings\n" unless ref($map) eq 'HASH';
        for my $key (keys %$map) {
            WorkflowStore::name($key);
            die "Duplicate handoff input '$key'\n" if $seen{$key}++;
            die "Reserved handoff input '$key'\n" if $key =~ /\A(?:authorization_id|shadow_authorization_id|run_overrides)\z/;
            die "Invalid binding for handoff input '$key'\n" unless defined($map->{$key}) && !ref($map->{$key})
                && $map->{$key} =~ /\A(?:initial|result)\.[a-zA-Z0-9_-]+\z/;
        }
    }
}

# Build request_refs inside the workflow transaction. Never take values
# from the caller or search earlier visits for a missing result field.
sub input_sql {
    my ($h,$project,$source,$visit,$index) = @_;
    my $sql = 'CREATE TEMP TABLE request_refs(name TEXT PRIMARY KEY, ref TEXT NOT NULL);';
    for my $field (qw(inputs optional_inputs)) {
        my $map = $h->{$field} // {};
        for my $key (sort keys %$map) {
            my ($scope,$name) = split /\./,$map->{$key};
            my ($table,$where) = $scope eq 'initial' ? ('instance_refs','') : ('transition_refs'," AND sequence=$visit");
            my ($dest,$ref) = map { WorkflowStore::quoted($_) } ($key,$name);
            $sql .= "INSERT INTO request_refs SELECT $dest,ref FROM $table
                WHERE project=$project AND instance=$source AND name=$ref$where;";
        }
        if ($field eq 'inputs') {
            my $required = keys %$map;
            $sql .= StateDB::guard('missing_handoff_input' . ($index ? "_$index" : ''),"(SELECT count(*) FROM request_refs)=$required");
        }
    }
    return $sql;
}

1;
