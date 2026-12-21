package SpecificationGit;
use strict;
use warnings;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Temp ();
use PortableSpecification ();
use SpecificationRoot ();
use TelosObligations ();
use WorkflowCheck ();

# Plumbing only. Neither the caller's index nor checkout filters are involved.
sub command {
    my ($target,$input,@args) = @_;
    local %ENV = %ENV;
    delete @ENV{qw(GIT_DIR GIT_COMMON_DIR GIT_WORK_TREE GIT_OBJECT_DIRECTORY
        GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_INDEX_FILE GIT_PREFIX)};
    $ENV{GIT_INDEX_FILE} = $target->{index} if defined $target->{index};
    my @repo = defined $target->{repository} ? ('--git-dir='.encode_utf8($target->{repository})) : ();
    return WorkflowCheck::command($input,'git','--no-replace-objects',@repo,@args);
}

sub git {
    my ($target,$input,@args) = @_;
    my ($status,$out,$err) = command($target,$input,@args);
    die "Specification Git command failed: $err\n" if $status;
    chomp $out;
    return $out;
}

sub target {
    my ($dir,$name,$embedded) = @_;
    die "Expected a branch name\n" unless $name =~ m{\A[A-Za-z0-9_][A-Za-z0-9_./-]*\z};
    my $ref = "refs/heads/$name";
    git({},'','check-ref-format',$ref);
    die "Use the repository root for --repository\n"
        if length git({},'','-C',$dir,'rev-parse','--show-prefix');
    my $path = git({},'','-C',$dir,'rev-parse','--path-format=absolute','--git-common-dir');
    my $repo = abs_path($path) // die "Cannot locate specification repository\n";
    return {repository=>SpecificationRoot::path_text($repo),branch=>$ref,prefix=>$embedded ? 'specification/' : ''};
}

sub writable {
    my ($target) = @_;
    my $ref = $target->{branch};
    my $list = git($target,'','worktree','list','--porcelain','-z');
    die "Specification branch $ref is checked out\n" if grep { $_ eq "branch $ref" } split /\0/,$list;
}

sub head {
    my ($target,$member) = @_;
    my $ref = $target->{branch};
    my $label = defined($member) ? "branch $ref for implementation repository '$member'" : "specification branch $ref";
    my ($status) = command($target,'','symbolic-ref','-q',$ref);
    die "\u$label must be a direct ref\n" unless $status == 256;
    my ($code,$oid) = command($target,'','rev-parse','--verify','-q',$ref);
    return '' if $code == 256 && !length git($target,'','for-each-ref','--count=1','refs/heads');
    chomp $oid;
    die "Cannot resolve $label\n" if $code || !TelosObligations::object_id($oid);
    return $oid;
}

sub contains {
    my ($target,$old,$new) = @_;
    return 1 if $old eq $new;
    return 0 unless length($old) && length($new);
    my ($code) = command($target,'','merge-base','--is-ancestor',$old,$new);
    die "Cannot verify specification ancestry\n" unless !$code || $code == 256;
    return !$code;
}

# Own only the exported paths. Include modes and every file below systems/
# and features/ so a new, unlisted file cannot disappear during publication.
sub tree_files {
    my ($target,$head) = @_;
    my $prefix = $target->{prefix};
    my %actual;
    if (length $head) {
        my $alternate = $prefix ? 'specification.json' : 'specification/specification.json';
        die "Conflicting specification roots on publication branch\n"
            if length git($target,'','ls-tree',$head,'--',$alternate,'.servitor/specification.json');
        if ($prefix) {
            my $entry = git($target,'','ls-tree',$head,'--','specification');
            die "Specification path is not a tree\n" if length($entry) && $entry !~ /^040000 tree /;
        }
        my @paths = map { "$prefix$_" } qw(project.md specification.json .gitattributes systems features);
        my $entries = git($target,'','ls-tree','-rz',$head,'--',@paths);
        for my $record (split /\0/,$entries) {
            my ($mode,$oid,$name) = $record =~ /\A(\d+) blob ([0-9a-f]+)\t(.+)\z/s;
            die "Unexpected specification tree entry\n" unless defined($name) && $mode eq '100644';
            $actual{$name} = $oid;
        }
    }
    return \%actual;
}

# Read only portable document blobs, never arbitrary tree paths or filters.
# Migration passes a verified tree. A new Workspace has no local ledger.
sub read_document {
    my ($target,$files) = @_;
    my $dir = File::Temp->newdir;
    for my $path (sort keys %$files) {
        my $name = substr($path,length $target->{prefix});
        die "Unexpected specification file $name\n" unless $name =~
            m{\A(?:specification\.json|project\.md|\.gitattributes|(?:systems|features)/[a-z][a-z0-9._-]{0,99}\.md)\z};
        if ($name =~ m{\A(systems|features)/} && !-d "$dir/$1") {
            mkdir "$dir/$1" or die "Create verification directory: $!\n";
        }
        my ($status,$bytes,$err) = command($target,'','cat-file','blob',$files->{$path});
        die "Cannot read specification file $path: $err\n" if $status;
        open my $fh,'>:raw',"$dir/$name" or die "Open specification file $name: $!\n";
        print {$fh} $bytes or die "Write specification file $name: $!\n";
        close $fh or die "Close specification file $name: $!\n";
    }
    return PortableSpecification::read_root("$dir");
}

sub resolve_commit {
    my ($target,$name,$side) = @_;
    my ($status,$oid,$err) = command($target,'','-c','core.warnAmbiguousRefs=true',
        'rev-parse','--verify','--end-of-options',"$name^{commit}");
    chomp $oid;
    die "Expected an unambiguous local commit for --$side\n"
        if $status || length($err) || !TelosObligations::object_id($oid);
    return $oid;
}

sub snapshot_at {
    my ($repo,$oid,$allow_absent) = @_;
    my $roots = git($repo,'','ls-tree','-z','--name-only',$oid,'--',
        'specification.json','specification/specification.json','.servitor/specification.json');
    my @names = split /\0/,$roots;
    die "Conflicting specification roots at $oid\n" if @names > 1;
    return undef if $allow_absent && (!@names || $names[0] eq '.servitor/specification.json');
    die "No portable specification at $oid. Compare commits in the specification repository itself.\n"
        unless @names && $names[0] ne '.servitor/specification.json';
    my $target = {%$repo,prefix=>$names[0] eq 'specification.json' ? '' : 'specification/'};
    return read_document($target,tree_files($target,$oid));
}

# Read only local Git objects. Keep the per-worktree Git directory so
# HEAD belongs to the selected checkout, not the primary worktree.
sub reader_environment {
    my %env = %ENV;
    delete @env{grep { /^GIT_/ } keys %env};
    @env{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS GIT_LITERAL_PATHSPECS)} = (1,'',0,1);
    return %env;
}

sub local_repository {
    my ($path) = @_;
    die "Expected a local Git repository directory\n" unless -d $path;
    my $dir = git({},'','-C',$path,'rev-parse','--show-prefix','--absolute-git-dir');
    die "Use the repository root for --repository\n" unless $dir =~ s/\A\n//;
    return {repository=>SpecificationRoot::path_text($dir)};
}

sub selected_commit {
    my ($repo,$bases,$side,$ref) = @_;
    # Permit ref names and numeric ancestry, excluding ranges, reflogs,
    # object searches, paths and revision options.
    my ($base,$suffix) = $ref =~ /\A(?!-)([^~^:\s{}]+)((?:[~^][0-9]*)*)\z/
        or die "Invalid Git reference for --$side\n";
    die "Invalid Git reference for --$side\n" if $base =~ /\.\./;
    my $oid = $bases->{$base} //= resolve_commit($repo,$base,$side);
    return length($suffix) ? resolve_commit($repo,$oid.$suffix,$side) : $oid;
}

# Restrict the walk to paths that can affect snapshot validation. Include
# prose and contracts so an unsealed edit between two good copies fails.
sub history {
    my ($path,$ref) = @_;
    require SpecificationComparison;
    local %ENV = reader_environment();
    my $repo = local_repository($path);
    my $tip = selected_commit($repo,{},'ref',$ref);
    die "Specification history requires a complete repository. Fetch the missing history first.\n"
        if git($repo,'','rev-parse','--is-shallow-repository') eq 'true';
    my $commits = git($repo,'',qw(rev-list --first-parent --reverse),$tip,'--',
        qw(specification.json project.md .gitattributes systems features specification .servitor/specification.json));
    my ($previous,@entries);
    for my $oid (split /\n/,$commits) {
        my $doc = eval { snapshot_at($repo,$oid,!defined($previous)) };
        die "Invalid specification at $oid: $@" if $@;
        next unless $doc;
        if ($previous) {
            next if $previous->{digest} eq $doc->{digest};
            eval { SpecificationComparison::compare($previous,$doc) };
            die "Invalid specification history at $entries[-1]{commit} and $oid: $@" if $@;
        }
        push @entries,{revision=>$doc->{revision},digest=>$doc->{digest},commit=>$oid};
        $previous = $doc;
    }
    die "No portable specification at $tip. Select the specification repository itself.\n" unless $previous;
    return {project_id=>$previous->{project_id},spec_id=>$previous->{spec_id},tip_commit=>$tip,
        approval=>'unverified',history=>\@entries};
}

sub compare_commits {
    my ($path,$from,$to) = @_;
    require SpecificationComparison;
    local %ENV = reader_environment();
    my $repo = local_repository($path);
    # Resolve a shared base once even if HEAD advances between reads.
    my %bases;
    my @commits = (selected_commit($repo,\%bases,'from',$from),selected_commit($repo,\%bases,'to',$to));
    my %snapshots;
    my @docs = map { $snapshots{$_} //= snapshot_at($repo,$_) } @commits;
    my $result = SpecificationComparison::publications(@docs);
    return {%$result,approval=>'unverified',from_commit=>$commits[0],to_commit=>$commits[1]};
}

sub base_files {
    my ($target,$head,$prior) = @_;
    my $prefix = $target->{prefix};
    my %actual = %{tree_files($target,$head)};
    my $files = $prior ? PortableSpecification::files($prior) : {};
    my %old;
    for my $key (sort keys %$files) {
        my $name = "$prefix$key";
        my $oid = delete $actual{$name};
        die "Specification base conflict at $name\n"
            unless defined $oid && $oid eq git($target,$files->{$key},'hash-object','--stdin');
        $old{$name} = $oid;
    }
    die "Specification base conflict: unexpected files\n" if keys %actual;
    return \%old;
}

sub candidate {
    my ($target,$base,$old,$snapshot,$request,$time) = @_;
    my $tmp = File::Temp->newdir;
    local $target->{index} = "$tmp/index";
    git($target,'','read-tree',length($base) ? $base : '--empty');
    my $files = PortableSpecification::files($snapshot);
    my $updates = '';
    for my $key (sort keys %$files) {
        my $name = $target->{prefix}.$key;
        my $hash = git($target,$files->{$key},'hash-object','-w','--stdin');
        delete $old->{$name};
        $updates .= "100644 $hash\t$name\0";
    }
    $updates .= "0 ".('0' x length($base))."\t$_\0" for sort keys %$old;
    git($target,$updates,'update-index','-z','--index-info');
    my $tree = git($target,'','write-tree');
    my @parents = length($base) ? ('-p',$base) : ();
    local @ENV{qw(GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL)} =
        ('Servitor','servitor@localhost') x 2;
    local $ENV{GIT_AUTHOR_DATE} = local $ENV{GIT_COMMITTER_DATE} = "\@$time +0000";
    # A backfill has a Telos reference, but no new publication request.
    my $msg = defined $request
        ? "Publish specification revision $snapshot->{revision}\n\n$snapshot->{digest}\nRequest: $request\n"
        : "Migrate specification revision $snapshot->{revision}\n\n$snapshot->{digest}\nTelos-Ref: telos:spec:$snapshot->{spec_id}:$snapshot->{revision}\n";
    my $oid = git($target,$msg,'commit-tree','--no-gpg-sign',$tree,@parents);
    die "Invalid specification candidate\n" unless TelosObligations::object_id($oid);
    return $oid;
}

sub land {
    my ($target,$write) = @_;
    my ($base,$candidate) = @$write{qw(base candidate)};
    my $head = head($target);
    return if contains($target,$candidate,$head);
    die "Specification branch moved after preparation. Expected $base, found $head\n" unless $head eq $base;
    writable($target);
    my $expected = length($base) ? $base : '0' x length($candidate);
    my ($status,undef,$err) = command($target,'','update-ref','--no-deref',$target->{branch},$candidate,$expected);
    die "Specification Git update conflicted or lost acknowledgement: $err\n"
        if $status && !contains($target,$candidate,head($target));
}

1;
