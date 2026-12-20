package PortableSpecification;
use strict;
use warnings;
use Encode qw(encode_utf8 decode FB_CROAK);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL O_RDONLY O_NOFOLLOW O_NONBLOCK);
use JSON::PP;
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();

# Version 1 represents one publication. Neither the checkout path nor the
# current head, execution history or approval receipts belong to its identity.
my $json = JSON::PP->new->canonical->utf8;
my $pretty = JSON::PP->new->canonical->pretty->utf8;
my $attributes = "/project.md -text\n/systems/*.md -text\n/features/*.md -text\n/specification.json -text\n";

sub entries {
    my ($dir) = @_;
    die "Expected directory $dir\n" if -l $dir || !-d $dir;
    opendir my $dh,$dir or die "Open $dir: $!\n";
    return grep { $_ ne '.' && $_ ne '..' } readdir $dh;
}

sub load_file {
    my ($path) = @_;
    die "Expected regular file $path\n" if -l $path || !-f $path;
    sysopen my $fh,$path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK or die "Open $path: $!\n";
    local $/;
    my $bytes = <$fh> // '';
    close $fh or die "Read $path: $!\n";
    die "NUL in $path\n" if index($bytes,"\0") >= 0;
    return decode('UTF-8',$bytes,FB_CROAK);
}

sub entity_path {
    my ($entry) = @_;
    my $id = TelosContracts::key($entry->{id});
    die "Invalid contract kind\n" unless ($entry->{kind}//'') =~ /\A(system|feature)\z/;
    return "$entry->{kind}s/$id.md";
}

sub from_publication {
    my ($project_id,$row) = @_;
    my $snapshot = {project_id=>$project_id,spec_id=>$row->{id},
        map { $_=>$row->{$_} } grep { exists $row->{$_} } qw(title revision body authority contracts)};
    return {%$snapshot,digest=>'sha256:'.TelosObligations::digest($snapshot)};
}

sub files {
    my ($snapshot) = @_;
    my $prose = TelosContracts::project_prose($snapshot->{body},
        $snapshot->{contracts}//TelosContracts::empty(),$snapshot->{authority}//TelosAuthority::empty());
    die "Published text disagrees with specification metadata\n" unless defined $prose;
    my %files = ('project.md'=>encode_utf8($prose),'.gitattributes'=>$attributes);
    my %manifest = (%$snapshot,version=>1);
    delete $manifest{body};
    if (my $graph = $snapshot->{contracts}) {
        my @entities;
        for my $entry (@{$graph->{entities}}) {
            my %meta = %$entry;
            $files{entity_path($entry)} = encode_utf8(delete $meta{operator});
            push @entities,\%meta;
        }
        $manifest{contracts} = {%$graph,entities=>\@entities};
    }
    $files{'specification.json'} = $pretty->encode(\%manifest);

    return \%files;
}

sub export_root {
    my ($root,$project_id,$row) = @_;
    $root =~ s{(?<=.)/+\z}{};
    my $snapshot = from_publication($project_id,$row);
    my $digest = $snapshot->{digest};
    my %files = %{files($snapshot)};

    # An interrupted export must never replace existing work. Write the
    # manifest last so an incomplete tree cannot be mistaken for a snapshot.
    unless (-e $root) { mkdir $root or die "Create $root: $!\n" }
    die "Export requires an empty directory or a fresh Git checkout\n"
        if grep { $_ ne '.git' } entries($root);
    for my $kind (qw(systems features)) {
        next unless grep { m{^$kind/} } keys %files;
        mkdir "$root/$kind" or die "Create $kind: $!\n";
    }
    for my $name ((sort grep { $_ ne 'specification.json' } keys %files),'specification.json') {
        my $path = "$root/$name";
        sysopen my $fh,$path,O_WRONLY|O_CREAT|O_EXCL or die "Create $path: $!\n";
        print {$fh} $files{$name} or die "Write $path: $!\n";
        close $fh or die "Close $path: $!\n";
    }
    my $checked = read_root($root);
    die "Export differs from publication\n" unless $checked->{digest} eq $digest;
    return {map { $_=>$checked->{$_} } qw(project_id spec_id revision digest)};
}

# Only inspection can display an unsealed edit. All other readers require
# the manifest to match the reconstructed publication.
sub read_root {
    my ($root) = @_;
    my $doc = read_candidate($root);
    my $declared = delete $doc->{declared_digest};
    die "Specification digest mismatch\n" unless defined($declared) && $declared eq $doc->{digest};
    return $doc;
}

sub read_candidate {
    my ($root) = @_;
    $root =~ s{(?<=.)/+\z}{};
    die "Expected specification directory\n" if -l $root || !-d $root;
    my $doc = JSON::PP->new->decode(load_file("$root/specification.json"));
    die "Expected version 1 specification\n" unless ref($doc) eq 'HASH'
        && $json->encode(delete $doc->{version}) eq '1';
    my $digest = delete $doc->{digest};
    my %allowed = map { $_=>1 } qw(project_id spec_id revision title authority contracts);
    die "Invalid specification metadata\n" if grep { !$allowed{$_} } keys %$doc;
    for my $key (qw(project_id spec_id title)) {
        die "Invalid $key\n" unless $json->encode($doc->{$key}) =~ /^"/
            && length($doc->{$key}) && index($doc->{$key},"\0")<0;
    }
    die "Invalid specification revision\n" unless $json->encode($doc->{revision}) =~ /\A[1-9][0-9]{0,17}\z/;
    my $authority = exists $doc->{authority}
        ? TelosAuthority::validate($doc->{authority},TelosAuthority::empty()) : TelosAuthority::empty();
    my $graph = exists $doc->{contracts} ? $doc->{contracts} : TelosContracts::empty();
    die "Invalid contracts\n" unless ref($graph) eq 'HASH' && ref($graph->{entities}) eq 'ARRAY'
        && ref($graph->{retired}) eq 'ARRAY';
    my %files;
    for my $dir (qw(systems features)) {
        next unless -e "$root/$dir" || -l "$root/$dir";
        $files{"$dir/$_"} = 1 for entries("$root/$dir");
    }
    for my $entry (@{$graph->{entities}}) {
        die "Invalid entity metadata\n" unless ref($entry) eq 'HASH' && !exists $entry->{operator};
        die "Invalid entity revision\n" unless $json->encode($entry->{revision}) =~ /\A[1-9][0-9]{0,17}\z/
            && $entry->{revision} <= $doc->{revision};
        my $path = entity_path($entry);
        die "Missing or duplicate contract $path\n" unless delete $files{$path};
        $entry->{operator} = load_file("$root/$path");
    }
    die "Unlisted contract file\n" if keys %files;
    # A single snapshot has no predecessor. Revalidate it as an unchanged
    # publication to check links and choices without assigning new revisions.
    my $text = TelosContracts::serialize($graph);
    my $checked = TelosContracts::snapshot($text,$authority,$graph,$authority,1);
    die "Inconsistent contract metadata\n" unless TelosContracts::serialize($checked) eq $text;
    $doc->{body} = load_file("$root/project.md") . TelosContracts::appendix($graph)
        . TelosAuthority::appendix($authority);
    return {%$doc,declared_digest=>$digest,digest=>'sha256:'.TelosObligations::digest($doc)};
}

1;
