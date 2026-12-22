package ResourceConfig;
use strict;
use warnings;
use JSON::PP;

# Read-only parsing shared by the meter and executor discovery.
my $json = JSON::PP->new->canonical->ascii;
{
    package ResourceConfig::Error;
    use overload '""' => sub { $_[0]{message} }, fallback => 1;
    sub new {
        my ($class, $code, $message) = @_;
        $message .= "\n" unless $message =~ /\n\z/;
        return bless { code => $code, message => $message }, $class;
    }
}
sub invalid { die ResourceConfig::Error->new('invalid', $_[0]) }
sub read_object {
    my ($path) = @_;
    invalid("Expected regular file $path\n") unless -f $path;
    open my $fh,'<:raw',$path or invalid("Cannot open $path: $!\n");
    my $length = read $fh,my $bytes,65537;
    die "Cannot read $path\n" unless defined $length;
    invalid("Cannot read $path\n") if $length > 65536;
    my $data = eval { decode_json($bytes) };
    invalid($@) if $@;
    invalid("Expected object in $path\n") unless ref($data) eq 'HASH';
    return $data;
}
sub amount {
    my ($value) = @_;
    invalid("Expected nonnegative integer (up to 15 digits)\n")
        unless $json->encode($value) =~ /\A[0-9]{1,15}\z/;
}
sub counters {
    my ($data) = @_;
    invalid("Expected metric object\n") unless ref($data) eq 'HASH';
    for my $name (keys %$data) {
        invalid("Invalid metric name\n") unless $name =~ /\A[a-z][a-z0-9_]{0,63}\z/;
        amount($data->{$name});
    }
    return $data;
}
sub config {
    my ($path) = @_;
    return {providers=>{},resources=>{}} unless -e $path || -l $path;
    my $cfg = read_object($path);
    for my $key (keys %$cfg) {
        invalid("Unknown resources.json field $key\n") unless $key =~ /\A(?:providers|resources|version|wait_on_refusal|reports)\z/;
    }
    invalid("Expected resources.json version 1 with resources and providers\n")
        unless ($cfg->{version}//'') eq '1' && ref($cfg->{resources}) eq 'HASH'
            && ref($cfg->{providers}) eq 'HASH';
    invalid("Expected boolean wait_on_refusal\n") if exists $cfg->{wait_on_refusal}
        && !JSON::PP::is_bool($cfg->{wait_on_refusal});
    for my $id (keys %{$cfg->{resources}}) {
        my $r = $cfg->{resources}{$id};
        invalid("Invalid resource $id\n") unless $id =~ /\A[a-z0-9][a-z0-9_.-]*\z/ && ref($r) eq 'HASH';
        for my $key (keys %$r) {
            if ($key eq 'limits') { counters($r->{$key}) }
            elsif ($key eq 'paused') { invalid("Expected boolean paused\n") unless JSON::PP::is_bool($r->{$key}) }
            elsif ($key eq 'max_parallel' || $key eq 'max_attempts') { amount($r->{$key}) }
            else { invalid("Unknown resource control $key\n") }
        }
    }
    for my $provider (keys %{$cfg->{providers}}) {
        my $id = $cfg->{providers}{$provider};
        invalid("Invalid resource binding for $provider\n") unless defined($id) && !ref($id)
            && exists $cfg->{resources}{$id} && $provider =~ /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/;
    }
    if (exists $cfg->{reports}) {
        invalid("Expected provider reports object\n") unless ref($cfg->{reports}) eq 'HASH';
        for my $provider (keys %{$cfg->{reports}}) {
            my $units = $cfg->{reports}{$provider};
            my %seen;
            invalid("Invalid reporting contract for $provider\n") unless exists $cfg->{providers}{$provider}
                && ref($units) eq 'ARRAY' && @$units && !grep {
                    !defined($_) || ref($_) || !/\A[a-z][a-z0-9_]{0,63}\z/ || $seen{$_}++
                } @$units;
        }
    }
    return $cfg;
}

1;
