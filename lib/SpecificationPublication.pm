package SpecificationPublication;
use strict;
use warnings;
use Fcntl qw(:flock);
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use PortableSpecification ();
use ProjectSpecification ();
use StateDB ();
use TelosObligations ();

my $db = $TelosObligations::db;
sub quote { TelosObligations::quote($_[0]) }
sub first { StateDB::query($db,$_[0],1)->[0] }

# Use the same lock for changing the destination and publishing, including
# the untracked path. Never hold a SQLite transaction across a Git command.
sub lock {
    my $key = TelosObligations::digest(TelosObligations::project());
    open my $fh,'>>',"$db.publication-$key.lock" or die "Open publication lock: $!\n";
    flock($fh,LOCK_EX) or die "Lock publication: $!\n";
    return $fh;
}

sub tracking {
    my $project = TelosObligations::project();
    my $target = first("SELECT repository,branch,prefix,head FROM specification_targets WHERE project=$project");
    return unless $target;
    my $pending = first("SELECT operation_id,spec_id,revision,base,candidate,digest
        FROM specification_writes WHERE project=$project AND completed=0");
    $target->{pending} = $pending if $pending;
    return $target;
}

sub pending_migration {
    my $project = TelosObligations::project();
    return first("SELECT operation_id,json_extract(record,'\$.branch') AS branch,
        json_extract(record,'\$.candidate') AS candidate,json_extract(record,'\$.revision') AS revision
        FROM specification_migrations WHERE project=$project AND state='prepared'");
}

sub check_migration {
    my $pending = pending_migration() or return;
    die "Resume or roll back pending specification migration $pending->{operation_id} first\n";
}

sub base {
    my ($target,$binding) = @_;
    my $head = SpecificationGit::head($target);
    SpecificationGit::writable($target);
    die "Specification branch history was replaced\n"
        if length($target->{head}//'') && !SpecificationGit::contains($target,$target->{head},$head);
    my $prior;
    if ($binding->{state} eq 'published') {
        my $row = ProjectSpecification::publication(@$binding{qw(spec_id current_revision)});
        $prior = PortableSpecification::from_publication($binding->{project_id},$row);
    }
    return ($head,SpecificationGit::base_files($target,$head,$prior));
}

sub configure {
    my ($command,$dir,$branch,$embedded) = @_;
    my $lock = lock();
    my $target = tracking();
    my $project = TelosObligations::project();
    if ($command eq 'spec tracking') {
        return $target if $target;
        my $migration = pending_migration();
        return $migration ? {state=>'migrating',migration=>$migration} : {state=>'untracked'};
    }
    check_migration();
    die "Resume pending specification publication $target->{pending}{operation_id} first\n"
        if $target && $target->{pending};
    if ($command eq 'spec untrack') {
        StateDB::transaction($db,"DELETE FROM specification_targets WHERE project=$project;");
        return {state=>'untracked'};
    }
    require SpecificationGit;
    my $next = SpecificationGit::target($dir,$branch,$embedded);
    if ($target) {
        die "Untrack the existing specification destination first\n"
            if grep { $target->{$_} ne $next->{$_} } qw(repository branch prefix);
        return $target;
    }
    my $binding = ProjectSpecification::inspect();
    die "Track from the publishing Project. Adopt an existing specification first if necessary.\n"
        unless $binding->{state} =~ /^(draft|published)$/ ||
            ($binding->{state} eq 'unbound' && !@{$binding->{candidates}});
    ($next->{head}) = base($next,$binding);
    ProjectSpecification::resolve() if $binding->{state} eq 'unbound';
    my $values = join ',',map { quote($_) } @$next{qw(repository branch prefix head)};
    StateDB::transaction($db,"INSERT INTO specification_targets VALUES($project,$values);");
    return $next;
}

# Run the actual publication guards and materialize the candidate inside a
# transaction that always rolls back. No preliminary event or admission leaks.
sub preview {
    my ($sql,$op,$binding) = @_;
    my $project = TelosObligations::project();
    my $select = ProjectSpecification::spec_row($project,"(s.id,r.revision) IN
        (SELECT spec_id,revision FROM spec_publications WHERE project=$project AND operation_id=$op)");
    my ($row) = @{StateDB::query($db,"BEGIN IMMEDIATE;\n$sql\n$select\nROLLBACK;")};
    die "Git publication must advance the bound Project specification\n"
        unless $row && $row->{id} eq $binding->{spec_id}
            && $row->{revision} == ($binding->{current_revision}//0)+1;
    ProjectSpecification::decode_spec($row);
    return PortableSpecification::from_publication($binding->{project_id},$row);
}

# Preserve command inputs, including the bytes of a temporary draft file.
# Never persist or execute a SQL program supplied by a recovery record.
sub payload {
    my ($command,$options,$body) = @_;
    my %args = map { $_=>"$options->{$_}" } grep { $_ ne 'body-file' } keys %$options;
    return JSON::PP->new->canonical->ascii->encode([$command,\%args,$body]);
}

sub recovery {
    my ($operation) = @_;
    my $project = TelosObligations::project();
    my $op = quote($operation);
    my $row = first("SELECT request,payload,completed FROM specification_writes
        WHERE project=$project AND operation_id=$op") or die "No Git publication for this operation\n";
    return if $row->{completed};
    die "Damaged Git publication request\n" unless sha256_hex($row->{payload}) eq $row->{request};
    my ($command,$args,$body) = @{decode_json($row->{payload})};
    die "Invalid Git publication request\n" unless $command =~ /\Aspec (publish|admit|revise-technical)\z/
        && ($args->{'operation-id'}//'') eq $operation && ($command ne 'spec publish' || defined $body);
    utf8::downgrade($_) for grep { defined } ($body,values %$args);
    return ($command,$args,$body);
}

sub pending_effect {
    my ($intent) = @_;
    my $project = TelosObligations::project();
    my $op = quote($intent->{operation_id});
    my ($write) = @{TelosObligations::read_rows("SELECT payload FROM specification_writes
        WHERE project=$project AND operation_id=$op AND completed=0")};
    return unless $write;
    my ($command,$args) = @{decode_json($write->{payload})};
    return ($args->{interview}//'') eq $intent->{instance} if $command eq 'spec admit';
    return ($args->{'source-instance'}//'') eq $intent->{instance}
        && ($args->{'source-visit'}//'') eq $intent->{visit};
}

sub publish {
    my ($sql,$result,$operation,$payload) = @_;
    my $request = sha256_hex($payload);
    my $lock = lock();
    my $project = TelosObligations::project();
    my $op = quote($operation);
    my $where = "project=$project AND operation_id=$op";
    my $target = tracking();
    my $write = defined $operation ? first("SELECT * FROM specification_writes WHERE $where") : undef;
    die "Specification operation reused with different inputs\n" if $write && $write->{request} ne $request;
    # A completed receipt remains valid after another revision or untracking.
    my $published = defined $operation && first("SELECT 1 FROM spec_publications WHERE $where");
    check_migration() unless $target || $published;
    if (!$target || $published) {
        return StateDB::transaction($db,$sql.$result);
    }
    die "Tracked specification publication requires --operation-id\n" unless defined $operation;
    die "Resume pending specification publication $target->{pending}{operation_id} first\n"
        if $target->{pending} && !$write;
    require SpecificationGit;
    my $binding = ProjectSpecification::local_binding();
    my $snapshot = preview($sql,$op,$binding);
    if ($write) {
        die "Specification candidate differs from the prepared publication\n"
            unless $snapshot->{digest} eq $write->{digest} && $target->{branch} eq $write->{branch};
        # A long interruption can outlive Git's retention of dangling objects.
        my ($missing) = SpecificationGit::command($target,'','cat-file','-e',$write->{candidate});
        if ($missing) {
            my ($base,$old) = base($target,$binding);
            die "Cannot reconstruct the prepared Git commit\n" unless $base eq $write->{base}
                && $write->{candidate} eq SpecificationGit::candidate($target,$base,$old,$snapshot,$request,$write->{prepared_at});
        }
    } else {
        my ($base,$old) = base($target,$binding);
        my $time = time;
        my $candidate = SpecificationGit::candidate($target,$base,$old,$snapshot,$request,$time);
        my $values = join ',',map { quote($_) } ($request,$payload,$time,@$snapshot{qw(spec_id revision)},
            $target->{branch},$base,$candidate,$snapshot->{digest});
        StateDB::transaction($db,"INSERT INTO specification_writes
            (project,operation_id,request,payload,prepared_at,spec_id,revision,branch,base,candidate,digest)
            VALUES($project,$op,$values);");
        $write = {base=>$base,candidate=>$candidate};
    }
    SpecificationGit::land($target,$write);
    my $commit = quote($write->{candidate});
    my $finish = "UPDATE specification_writes SET completed=1,payload=NULL WHERE $where AND candidate=$commit AND completed=0;"
        . StateDB::guard('specification_write_conflict','changes()=1')
        . "UPDATE specification_targets SET head=$commit WHERE project=$project;";
    return StateDB::transaction($db,$sql.$finish.$result);
}

1;
