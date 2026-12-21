package SpecificationDiff;
use strict;
use warnings;
use utf8;
use Encode qw(encode_utf8 decode FB_CROAK);
use File::Temp ();
use WorkflowCheck ();

# No Git configuration, text conversion or external diff drivers. The
# labels and locale keep the patch independent of paths and timestamps.
sub narrative {
    my ($text,$from,$to) = @_;
    my @files;
    for my $side (qw(before after)) {
        my $file = File::Temp->new(TMPDIR=>1);
        binmode $file,':raw';
        print {$file} encode_utf8($text->{$side}) or die "Write comparison: $!\n";
        $file->flush or die "Flush comparison: $!\n";
        push @files,$file;
    }
    local $ENV{LC_ALL} = 'C';
    my ($status,$out,$err) = WorkflowCheck::command('','diff','-au',
        '--label',"project.md (revision $from)",'--label',"project.md (revision $to)",
        '--',map { $_->filename } @files);
    die "Cannot compare Project text with diff: $err\n" unless $status == 256;
    return decode('UTF-8',$out,FB_CROAK);
}

sub field {
    my ($sign,$name,$value) = @_;
    return '' unless defined $value;
    $value = join(', ',@$value) if ref($value) eq 'ARRAY';
    $value =~ s/\n/\n$sign   /g;
    return "$sign $name  $value\n";
}

sub authority {
    my ($label,$entry) = @_;
    my ($a,$b) = @$entry{qw(before after)};
    if ($entry->{change} eq 'reordered') {
        return "\n$label order\n".field('-','IDs',$a).field('+','IDs',$b);
    }
    my $out = "\n$label $entry->{id} ($entry->{change})\n";
    for my $name (@{$entry->{fields} // [qw(kind value basis)]}) {
        $out .= field('-',$name,$a->{$name}) if $a;
        $out .= field('+',$name,$b->{$name}) if $b;
    }
    return $out;
}

sub contract {
    my ($entry) = @_;
    my ($a,$b) = @$entry{qw(before after)};
    return "\nContract $entry->{id} (introduced and retired between revisions)\n" unless $a || $b;
    my $label = ucfirst(($a // $b)->{kind})." $entry->{id}";
    if (!$a || !$b) {
        my $record = $a // $b;
        my $out = "\n$label ($entry->{change}, revision $record->{revision})\n";
        for my $name (qw(operator depends_on technical)) {
            next if ref($record->{$name}) && !@{$record->{$name}};
            $out .= field($a ? '-' : '+',$name,$record->{$name});
        }
        return $out;
    }
    my $out = "\n$label (revision $a->{revision} → $b->{revision})\n";
    return $out."  Same terms at both revisions.\n" if $entry->{change} eq 'revision_only';
    for my $edit (@{$entry->{edits}}) {
        if ($edit->{kind} eq 'operator') {
            $out .= field('-','operator',$a->{operator}).field('+','operator',$b->{operator});
        } elsif ($edit->{change} eq 'changed') {
            $out .= "  Technical choice $edit->{id} changed (".join(', ',@{$edit->{fields}}).")\n";
        } else {
            my $sign = $edit->{change} eq 'added' ? '+' : '-';
            $out .= field($sign,$edit->{kind},$edit->{id});
        }
    }
    return $out;
}

sub render {
    my ($preview,$title) = @_;
    my $changes = $preview->{changes};
    my $source = exists $preview->{from_revision} ? 'published' : 'discussion';
    my $from = $preview->{from_revision} // $preview->{discussion_revision};
    my $to = $preview->{to_revision} // $preview->{opened_revision} // $preview->{current_revision};
    my $label = exists $preview->{opened_revision} ? 'last opened' : 'published';
    $title //= $preview->{title} // $preview->{current}{title};
    my $out = exists $preview->{from_commit}
        ? "$title · Spec revision $from → $to · Git · approval unverified\n"
            . "$preview->{from_commit} → $preview->{to_commit}\n"
        : "$title · $source revision $from → $label revision $to\n";
    $out .= "Already submitted against revision $preview->{target_revision}.\n" if ($preview->{status}//'') eq 'recorded';
    my $body = '';
    $body .= "\n".narrative($changes->{narrative},$from,$to) if $changes->{narrative};
    $body .= authority('Decision',$_) for @{$changes->{decisions}};
    $body .= authority('Technical choice',$_) for @{$changes->{technical}};
    $body .= contract($_) for @{$changes->{contracts}};
    $out .= length($body) ? $body : "No changes to the narrative, authority or contracts.\n";
    # A portable document may contain terminal controls. Preserve the exact
    # bytes in JSON and make controls visible on the terminal.
    $out =~ s/((?!\n)[\p{Cc}\p{Bidi_Control}\p{Zl}\p{Zp}])/sprintf('\\x{%02X}',ord($1))/ge;
    return $out;
}

1;
