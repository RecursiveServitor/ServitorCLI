package TelosAuthority;
use strict;
use warnings;
use JSON::PP;
use TelosObligations ();

my $json = JSON::PP->new->canonical;
my %label = (requirement=>'Required', preference=>'Preferred', observation=>'Observed', delegated=>'Delegated');

sub empty { return {version=>1,decisions=>[],technical=>[]} }
sub serialize { $json->encode($_[0]) }

sub field {
    my ($entry,$name) = @_;
    my $value = $entry->{$name};
    die "Expected single-line text for $name\n" unless TelosObligations::text($value)
        && serialize($value) =~ /^"/ && $value !~ /[\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]/;
    return $value;
}

sub entries {
    my ($list,$operator) = @_;
    die "Expected a list of decisions or technical choices\n" unless ref($list) eq 'ARRAY';
    my %index;
    for my $item (@$list) {
        die "Invalid decision fields\n" unless ref($item) eq 'HASH' && keys(%$item) == ($operator ? 4 : 3);
        my $id = field($item,'id');
        die "Invalid decision ID '$id'\n" unless $id =~ /\A[a-z][a-z0-9._-]{0,99}\z/;
        die "Repeated decision ID '$id'\n" if exists $index{$id};
        field($item,'basis');
        field($item,'value');
        die "Unknown decision kind for '$id'\n" if $operator && !$label{field($item,'kind')};
        $index{$id} = $item;
    }
    return \%index;
}

sub validate {
    my ($record,$base) = @_;
    die "Expected version 1 authority with decisions and technical choices\n"
        unless ref($record) eq 'HASH' && keys(%$record)==3 && serialize($record->{version}) eq '1';
    my $rules = entries($record->{decisions},1);
    my $choices = entries($record->{technical},0);
    for my $prior (@{$base->{decisions} // []}) {
        die "Missing prior decision '$prior->{id}'. Record any change of authority explicitly.\n"
            unless exists $rules->{$prior->{id}};
    }
    for my $id (sort keys %$rules) {
        my $rule = $rules->{$id};
        next unless $rule->{kind} eq 'requirement';
        die "Technical choice '$id' conflicts with the operator requirement\n"
            if $choices->{$id} && $choices->{$id}{value} ne $rule->{value};
    }
    return $record;
}

sub parse {
    my ($text,$base) = @_;
    die "Missing authority record\n" unless TelosObligations::text($text);
    return validate($json->decode($text),$base);
}

# Only operator decisions are part of the approval subject. Indented text
# keeps quoted examples and markup literal in the Markdown preview.
sub appendix {
    my ($record) = @_;
    return '' unless @{$record->{decisions}};
    my @lines = map {
        "    $label{$_->{kind}}  $_->{id} = $_->{value}\n    Basis  $_->{basis}"
    } @{$record->{decisions}};
    return "\n\n## Decision authority\n\n" . join("\n\n",@lines) . "\n";
}

sub check_interpretation {
    my ($instance,$refs) = @_;
    my $base = $instance->{refs}{base_authority};
    my $record = parse($refs->{authority},defined($base) ? parse($base) : empty());
    $refs->{authority} = serialize($record);
}

sub prepare_review {
    my ($instance,$refs) = @_;
    my $source = $instance->{refs}{authority};
    return unless defined $source; # Previously admitted interviews
    my $record = parse($source);
    die "Missing operator-facing draft\n" unless TelosObligations::text($refs->{draft});
    die "Leave the Decision authority section to the review workflow\n"
        if $refs->{draft} =~ /^## Decision authority\s*$/m;
    $refs->{draft} .= appendix($record);
}

# A downstream workflow may replace the technical choices without writing
# to the approval record. Only the original input supplies constraints.
sub check_technical {
    my ($instance,$refs) = @_;
    my $record = parse($instance->{refs}{authority});
    my $choices = exists $refs->{technical} ? $json->decode($refs->{technical}) : $record->{technical};
    validate({%$record,technical=>$choices});
    $refs->{technical} = serialize($choices);
}

1;
