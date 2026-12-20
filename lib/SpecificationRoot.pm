package SpecificationRoot;
use strict;
use warnings;
use Cwd qw(abs_path);
use Encode qw(encode_utf8 decode FB_CROAK);
use Fcntl qw(:flock);
use File::Basename qw(basename dirname);
use File::Spec;
use File::Temp ();
use JSON::PP;
use PortableSpecification ();
use Runs ();

# A checkout may carry one snapshot or a reference to one. Never search
# neighbouring repositories by name or use IDs from Git as runtime scopes.
my $json = JSON::PP->new->canonical->pretty->utf8;
sub present { -e $_[0] || -l $_[0] }
sub path_text { my ($path) = @_; return decode('UTF-8',$path,FB_CROAK) }

# Serialize linking with the local check through first publication or
# adoption. Use the same checkout lock as project initialization.
sub checkout_lock {
    my ($mode) = @_;
    my $base = Runs::project();
    open my $lock,'<',$base or die "Open project $base: $!\n";
    flock($lock,$mode) or die "Lock project $base: $!\n";
    return $lock;
}

# Do not claim a legacy project's unrelated specification.json. A
# recognizable manifest still counts if its Markdown has gone missing.
sub candidate {
    my ($dir) = @_;
    my $file = "$dir/specification.json";
    return 0 unless present($file);
    return 1 if present("$dir/project.md") || -l $file || -l $dir;
    my $doc = eval { JSON::PP->new->decode(PortableSpecification::load_file($file)) };
    return ref($doc) eq 'HASH' && exists $doc->{project_id} && exists $doc->{spec_id};
}

sub reference {
    my ($path) = @_;
    my $ref = JSON::PP->new->decode(PortableSpecification::load_file($path));
    die "Invalid specification link $path\n" unless ref($ref) eq 'HASH' && keys(%$ref)==4
        && encode_json($ref->{version}) eq '1'
        && !grep { encode_json($ref->{$_}) !~ /^"/ || !length($ref->{$_})
            || index($ref->{$_},"\0") >= 0 } qw(project_id spec_id root);
    die "Specification link must be relative to the checkout\n" if File::Spec->file_name_is_absolute($ref->{root});
    return $ref;
}

sub snapshot {
    my ($root,$link,$reader) = @_;
    $root =~ s{(?<=.)/+\z}{};
    die "Missing specification root $root. Use 'servitor project specification --link PATH' after moving it.\n"
        unless -f "$root/specification.json";
    # Inspect the target as well. Following a link to one of two roots
    # must not resolve an ambiguity that the checkout itself rejects.
    my $path = abs_path($root) // die "Cannot resolve $root\n";
    die "Conflicting specification roots in $path\n"
        if candidate("$path/specification") || present("$path/.servitor/specification.json");
    if (basename($path) eq 'specification' && !present("$path/.git")) {
        my $parent = dirname($path);
        die "Conflicting specification roots in $parent\n"
            if candidate($parent) || present("$parent/.servitor/specification.json");
    }
    my $doc = ($reader // \&PortableSpecification::read_root)->($root);
    die "Specification link conflicts with the Project or specification ID at $root\n"
        if $link && ($link->{project_id} ne $doc->{project_id} || $link->{spec_id} ne $doc->{spec_id});
    return $doc;
}

sub discover {
    my ($reader) = @_;
    my $base = Runs::project();
    my $file = "$base/.servitor/specification.json";
    my @roots = grep { candidate($_) } ($base,"$base/specification");
    my $linked = present($file) ? 1 : 0;
    die "Conflicting specification roots in $base. Keep one dedicated root, embedded root or link.\n"
        if @roots + $linked > 1;
    return unless @roots || $linked;
    die "Symlinked .servitor directory cannot supply a specification link\n" if $linked && -l "$base/.servitor";
    my $ref = $linked ? reference($file) : undef;
    my $root = $linked ? "$base/".encode_utf8($ref->{root}) : $roots[0];
    my $doc = snapshot($root,$ref,$reader);
    return {document=>$doc,root=>path_text(abs_path($root) // die "Cannot resolve $root\n"),
        layout=>$linked ? 'linked' : $root eq $base ? 'dedicated' : 'embedded'};
}

# The locator may change when one checkout moves. A repair must retain
# both identities, even if the previous target is no longer available.
sub connect {
    my ($target,$validate) = @_;
    my $base = Runs::project();
    my $dir = "$base/.servitor";
    my $file = "$dir/specification.json";
    my $lock = checkout_lock(LOCK_EX);
    die "Expected directory $dir\n" if -l $dir || (-e $dir && !-d _);
    die "Conflicting specification roots. This checkout already contains a specification.\n"
        if candidate($base) || candidate("$base/specification");
    die "Supply the specification directory after --link\n" unless length $target;
    my $previous = present($file) ? reference($file) : undef;
    my $doc = snapshot($target,$previous);
    $validate->($doc);
    my $root = abs_path($target) // die "Cannot resolve $target\n";
    my $relative = path_text(File::Spec->abs2rel($root,$base));
    return if $previous && $previous->{root} eq $relative;
    unless (-d $dir) { mkdir $dir or die "Create $dir: $!\n" }
    my $tmp = File::Temp->new(DIR=>$dir);
    print {$tmp} $json->encode({version=>1,root=>$relative,
        project_id=>$doc->{project_id},spec_id=>$doc->{spec_id}}) or die "Write link: $!\n";
    close $tmp or die "Close link: $!\n";
    if ($previous) { rename "$tmp",$file or die "Update $file: $!\n" }
    else { link "$tmp",$file or die "Create $file: $!\n" }
}

1;
