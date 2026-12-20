package SpecificationMigration;
use strict;
use warnings;
use File::Temp ();
use Fcntl qw(LOCK_SH);
use JSON::PP;
use SpecificationRoot ();
use PortableSpecification ();
use ProjectSpecification ();
use SpecificationGit ();
use SpecificationPublication ();
use StateDB ();
use TelosObligations ();

my $db = $TelosObligations::db;
my $json = JSON::PP->new->canonical;
sub quote { TelosObligations::quote($_[0]) }

# Read the actual committed blobs through the offline reader. Only materialize
# paths already matched against the exporter, with no checkout filters or hooks.
sub verify {
    my ($target,$commit,$snapshot) = @_;
    my $files = SpecificationGit::base_files($target,$commit,$snapshot);
    my $dir = File::Temp->newdir;
    for my $path (sort keys %$files) {
        my $name = substr($path,length $target->{prefix});
        if ($name =~ m{\A(systems|features)/} && !-d "$dir/$1") {
            mkdir "$dir/$1" or die "Create verification directory: $!\n";
        }
        my ($status,$bytes,$err) = SpecificationGit::command($target,'','cat-file','blob',$files->{$path});
        die "Cannot read migrated file $path: $err\n" if $status;
        open my $fh,'>:raw',"$dir/$name" or die "Open migrated file $name: $!\n";
        print {$fh} $bytes or die "Write migrated file $name: $!\n";
        close $fh or die "Close migrated file $name: $!\n";
    }
    my $doc = PortableSpecification::read_root("$dir");
    die "Migrated revision $snapshot->{revision} differs from its Telos publication\n"
        unless $doc->{digest} eq $snapshot->{digest};
    return $files;
}

# Nothing is visible on the branch until the complete chain has round-tripped.
# A retry can reconstruct even pruned objects from the immutable publications.
sub build {
    my ($target,$base,$binding) = @_;
    my ($id,$spec,$last) = @$binding{qw(project_id spec_id current_revision)};
    my $parent = $base;
    my $files = SpecificationGit::base_files($target,$base,undef);
    my @history;
    for my $revision (1..$last) {
        my $ref = "telos:spec:$spec:$revision";
        my $row = ProjectSpecification::publication($spec,$revision)
            or die "Missing specification history at $ref\n";
        my $snapshot = PortableSpecification::from_publication($id,$row);
        $parent = SpecificationGit::candidate($target,$parent,$files,$snapshot,undef,$row->{published_at});
        $files = verify($target,$parent,$snapshot);
        push @history,{ref=>$ref,digest=>$snapshot->{digest},commit=>$parent};
    }
    return {%$target,project_id=>$id,spec_id=>$spec,revision=>$last,base=>$base,
        candidate=>$parent,history=>\@history};
}

sub migrate {
    my ($operation,$rollback,@destination) = @_;
    my $checkout = SpecificationRoot::checkout_lock(LOCK_SH);
    my $lock = SpecificationPublication::lock();
    my $project = TelosObligations::project();
    my $op = quote($operation);
    my $where = "project=$project AND operation_id=$op";
    my $row = SpecificationPublication::first("SELECT state,record FROM specification_migrations WHERE $where");
    my $saved = $row && $json->decode($row->{record});
    my $target = @destination ? SpecificationGit::target(@destination) : undef;
    if ($saved) {
        $target //= {map { $_=>$saved->{$_} } qw(repository branch prefix)};
        die "Migration operation reused with another destination\n"
            if grep { $target->{$_} ne $saved->{$_} } qw(repository branch prefix);
        if ($rollback && $row->{state} eq 'completed') {
            die "Already migrated. Use spec untrack to stop future Git publication.\n";
        }
        if ($rollback && $row->{state} eq 'prepared') {
            # No binding changed yet. Never rewind or delete a branch, even
            # when Git already installed the commits before a lost reply.
            StateDB::transaction($db,"UPDATE specification_migrations SET state='rolled_back'
                WHERE $where AND state='prepared';".StateDB::guard('migration_changed','changes()=1'));
            $row->{state} = 'rolled_back';
        }
        return {%$saved,operation_id=>$operation,state=>$row->{state}} unless $row->{state} eq 'prepared';
    } else {
        die "No such specification migration. Supply --repository and --branch to start one.\n" unless $target;
        SpecificationPublication::check_migration();
    }
    die "Untrack the existing specification destination first\n" if SpecificationPublication::tracking();
    my $binding = ProjectSpecification::inspect();
    die "Migration requires a published Project specification ($binding->{state})\n"
        unless $binding->{state} eq 'published';
    SpecificationGit::writable($target);
    my $base = $saved ? $saved->{base} : SpecificationGit::head($target);
    my $plan = build($target,$base,$binding);
    my $record = quote($json->encode($plan));
    my ($id,$spec,$rev) = map { quote($_) } @$plan{qw(project_id spec_id revision)};
    my $guard = StateDB::guard('migration_source_changed',"EXISTS (
        SELECT 1 FROM project_specifications p JOIN specs s ON s.id=p.spec_id AND s.project=p.scope
        WHERE p.scope=$project AND p.project_id=$id AND p.spec_id=$spec AND s.current_revision=$rev
        AND (SELECT count(*) FROM spec_revisions WHERE spec_id=s.id)=s.current_revision)");
    if ($saved) {
        die "Specification history differs from the prepared migration\n"
            unless $json->encode($plan) eq $json->encode($saved);
    } else {
        StateDB::transaction($db,$guard."INSERT INTO specification_migrations
            (project,operation_id,state,record) VALUES($project,$op,'prepared',$record);");
    }
    SpecificationGit::land($target,$plan);
    die "Migration branch changed before activation\n" unless SpecificationGit::head($target) eq $plan->{candidate};
    my $values = join ',',map { quote($_) } @$plan{qw(repository branch prefix candidate)};
    StateDB::transaction($db,$guard."INSERT INTO specification_targets VALUES($project,$values);
        UPDATE specification_migrations SET state='completed' WHERE $where AND state='prepared' AND record=$record;"
        . StateDB::guard('migration_changed','changes()=1'));
    return {%$plan,operation_id=>$operation,state=>'completed'};
}

1;
