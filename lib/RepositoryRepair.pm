package RepositoryRepair;
use strict;
use warnings;
use Encode qw(encode_utf8 decode FB_CROAK);
use File::Temp ();
use JSON::PP ();
use DeliveryEvidence ();
use ExecutorProfiles ();
use ProjectSpecification ();
use RepositoryEvidence ();
use SpecificationPublication ();
use SpecificationGit ();
use TelosObligations ();

my $json = JSON::PP->new->canonical;
sub same { $json->encode($_[0]) eq $json->encode($_[1]) }

# The two incoming transitions must be actual controller actions. Neither
# accumulated refs nor a provider-supplied delivery string conveys authority.
sub bind {
    my ($data,$initial,$history,$lookup,$names) = @_;
    my $intent = $data->{effect};
    my %grants;
    die "Repair requires a failed review and implementation proposal\n" unless @$history >= 2;
    my @prior;
    for my $edge (@$history[-2,-1]) {
        my $action = $lookup->($edge->{operation_id});
        my $d = $action && $action->{data};
        die "Untrusted repair transition\n" unless $d && $action->{state} eq 'applied'
            && $action->{instance} eq $data->{instance} && $action->{id} eq $edge->{operation_id}
            && $action->{sequence}+1 == $edge->{sequence} && same($d->{transition},$edge)
            && $d->{policy_digest} eq $data->{policy_digest} && same($d->{initial_refs},$initial)
            && ($d->{authorization_id}//'') eq ($data->{authorization_id}//'');
        push @prior,$d;
    }
    my ($review,$proposal) = @prior;
    my $check = $review->{delivery_receipt};
    my $edit = $intent->{inputs}{edit};
    die "Repair requires a proposal for the reviewed candidate\n"
        unless $proposal->{scheduled} && defined $edit && ($history->[-1]{refs}{edit}//'') eq $edit
            && ($proposal->{result}{refs}{edit}//'') eq $edit
            && ($proposal->{result}{refs}{candidate}//'') eq $intent->{candidate};
    die "Repair requires correction Work\n" unless $initial->{requested_work}
        && $json->decode($initial->{work_request})->{kind} eq 'correction';
    for my $name (@{$names // [$intent->{target}]}) {
        die "Repair requires a failed check for '$name'\n"
            unless $check && $check->{kind} eq 'git_repositories' && $check->{status} eq 'repair'
                && $check->{candidate} eq $intent->{candidate} && $check->{requested_work} eq $initial->{requested_work}
                && $json->encode($check) eq ($history->[-2]{refs}{delivery}//'')
                && $review->{delivery_check}{selective_reverification}
                && grep { $_->{outcome} eq 'fail'
                    && same($check->{repository_scope}[$_->{index}]{repositories},[$name]) } @{$check->{observations}//[]};
        $grants{$name} = $review->{repair_grants}{$name} or die "No Project repair grant for '$name'\n";
    }
    $intent->{repair} = {($names ? (grants=>\%grants) : (grant=>$grants{$intent->{target}})),
        snapshot=>$check->{snapshot},initial=>$initial,
        review=>$history->[-2]{operation_id},proposal=>$history->[-1]{operation_id}};
}

sub git { SpecificationGit::git(@_) }

# Use a private index and literal UTF-8 substitution, never a provider
# command, patch path, checkout, clean filter or working tree.
sub prepare {
    my ($target,$parent,@edits) = @_;
    my $path = $edits[0]{path};
    my $entry = git($target,'','ls-tree',$parent,'--',":(literal)$path");
    my ($mode,$oid) = $entry =~ /\A(100644|100755) blob ([a-f0-9]+)\t\Q$path\E\z/
        or die "Repair requires an existing regular file\n";
    die "Repair file exceeds 1 MiB\n" if git($target,'','cat-file','-s',$oid) > 1048576;
    my ($status,$bytes) = SpecificationGit::command($target,'','cat-file','blob',$oid);
    die "Expected a text file\n" if $status || $bytes =~ /\0/;
    my $text = decode('UTF-8',$bytes,FB_CROAK);
    my $original = $text;
    my @changes;
    for my $edit (@edits) {
        my ($before,$after) = @$edit{qw(before after)};
        my $start = index($text,$before);
        die "Repair needs one exact match\n" if $start < 0 || index($text,$before,$start+1) >= 0;
        push @changes,[$start,length($before),$after];
    }
    # Every offset refers to the same parent blob, regardless of proposal order.
    my $limit = length $text;
    for my $change (sort { $b->[0] <=> $a->[0] } @changes) {
        my ($start,$length,$after) = @$change;
        die "Overlapping repair edits\n" if $start+$length > $limit;
        substr($text,$start,$length) = $after;
        $limit = $start;
    }
    die "Repair makes no change\n" if $text eq $original;
    return ($mode,encode_utf8($text));
}

sub stage_commit {
    my ($target,$parent,$files,$message) = @_;
    my $tmp = File::Temp->newdir;
    local $target->{index} = "$tmp/index";
    git($target,'','read-tree',$parent);
    my $updates = '';
    for my $path (sort keys %$files) {
        my ($mode,$bytes) = @{$files->{$path}};
        my $blob = git($target,$bytes,'hash-object','-w','--stdin');
        $updates .= "$mode $blob\t$path\0";
    }
    git($target,$updates,'update-index','-z','--index-info');
    my $tree = git($target,'','write-tree');
    local @ENV{qw(GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL)} =
        ('Servitor','servitor@localhost') x 2;
    my $commit = git($target,$message,'commit-tree','--no-gpg-sign',$tree,'-p',$parent);
    return $commit;
}

sub apply {
    my ($target,$parent,$path,$mode,$bytes,$marker,$message) = @_;
    my $commit = stage_commit($target,$parent,{$path=>[$mode,$bytes]},$message);
    return publish($target,$parent,$commit,$marker);
}

sub publish {
    my ($target,$parent,$commit,$marker) = @_;
    # The operation ref and compare-and-swap land together. A lost
    # acknowledgement can be observed even if the branch has since moved.
    SpecificationGit::writable($target);
    git($target,"update $target->{branch} $commit $parent\ncreate $marker $commit\n",
        'update-ref','--no-deref','--stdin');
    return $commit;
}

sub validate_edit {
    my ($entry,$edit) = @_;
    ExecutorProfiles::fields('repair edit',$edit,qw(path before after));
    die "Expected literal path, before and after strings\n"
        if grep { !ExecutorProfiles::string($_) || /\0/ } @$edit{qw(path before after)};
    die "Path outside Project repair grant\n" unless grep { $_ eq $edit->{path} } @{$entry->{repair_paths}};
    die "Expected a nonempty change\n" unless length($edit->{before}) && $edit->{before} ne $edit->{after};
}

sub authorize {
    my ($initial,$targets) = @_;
    my $spec = DeliveryEvidence::publication($initial);
    my $binding = ProjectSpecification::local_binding();
    my $tracked = SpecificationPublication::tracking();
    die "Specification changed before repair\n"
        unless $tracked && $binding->{state} eq 'published' && !$tracked->{pending}
            && $binding->{spec_id} eq $spec->{id} && $binding->{current_revision} == $spec->{revision}
            && SpecificationGit::head($tracked) eq $tracked->{head};
    die "Specification changed or shares the repair repository\n"
        if grep { $_->{repository} eq $tracked->{repository} } @$targets;
    my ($id) = $initial->{requested_work} =~ /\Atelos:work:([^:]+):1\z/ or die "Invalid Work\n";
    my $project = TelosObligations::project();
    my $work = TelosObligations::quote($id);
    die "Repair requires open correction Work\n"
        unless $json->decode($initial->{work_request})->{kind} eq 'correction'
            && @{TelosObligations::read_rows("SELECT id FROM telos_work WHERE project=$project AND id=$work
                AND state='open' AND revision=1 AND current_revision=1")};
}

sub execute {
    my ($intent,$write) = @_;
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS)} = (1,'',0);
    my ($name,$op,$repair) = @$intent{qw(target operation_id repair)};
    die "Invalid repair operation\n" unless $repair && TelosObligations::token($op);
    my ($initial,$snapshot) = @$repair{qw(initial snapshot)};
    my $members = RepositoryEvidence::registry();
    my $target = RepositoryEvidence::target($members,$name);
    my $entry = $members->{$name};
    die "Project repair grant changed\n" unless $entry->{repair_paths}
        && TelosObligations::digest({entry=>$entry,target=>$target}) eq $repair->{grant};
    my $edit = $json->decode($intent->{inputs}{edit});
    validate_edit($entry,$edit);
    my $parent = $snapshot->{repositories}{$name};
    my $marker = 'refs/servitor/repairs/'.TelosObligations::digest([$op]);
    my $message = "Repair $name for $initial->{requested_work}\n\nServitor-Intent: ".TelosObligations::digest($intent);
    my $commit = git($target,'','for-each-ref','--format=%(objectname)',$marker);
    if ($commit) {
        die "Conflicting repair receipt\n" unless TelosObligations::object_id($commit)
            && git($target,'','show','-s','--format=%P%n%B',$commit) eq "$parent\n$message";
    } else {
        authorize($initial,[$target]);
        my $capture = RepositoryEvidence::capture($initial->{spec},[keys %{$snapshot->{repositories}}]);
        die "Repair candidate changed\n" unless same($capture->{snapshot},$snapshot)
            && $capture->{candidate} eq $intent->{candidate};
        SpecificationGit::writable($target);
        my ($mode,$bytes) = prepare($target,$parent,$edit);
        return {state=>'absent'} unless $write;
        $commit = apply($target,$parent,$edit->{path},$mode,$bytes,$marker,$message);
    }
    return {state=>'present',target=>$name,candidate=>$intent->{candidate},release=>$commit,
        parent=>$parent,path=>$edit->{path},review=>$repair->{review},proposal=>$repair->{proposal}};
}

1;
