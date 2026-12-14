package Project;
use strict;
use warnings;
use JSON::PP;
use IPC::Open2;
use Exporter 'import';
use File::Temp qw(tempfile);
use Digest::SHA qw(sha256_hex);
our @EXPORT = qw(read_bytes save_bytes api store_json store_bytes emit report count_trial);

# Optional counters for comparing the two observation strategies. Keep
# diagnostics out of the report so both strategies produce the same ref.
my %stats = (cli=>0,bytes=>0,snapshot=>0,trials=>0,children=>0);
sub count_trial { ++$stats{trials}; $stats{children} += $_[0] // 0 }
sub receipt {
    ++$stats{cli};
    $stats{bytes} += length($_[0]);
    $stats{snapshot} += length($_[0]) if $_[1] eq 'project';
}

sub read_bytes {
    open my $f,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$f>;
}
sub save_bytes {
    open my $f,'>:raw',$_[0] or die "$_[0]: $!";
    print {$f} $_[1] or die $!;
    close $f or die $!;
}
sub api {
    open my $f,'-|',$ENV{SERVITOR_CLI},@_ or die $!;
    local $/;
    my $value = <$f>;
    close $f or die "failed @_";
    receipt($value,$_[0]);
    return decode_json($value);
}
sub store_json { return store_bytes(JSON::PP->new->canonical->ascii->encode($_[0])) }
sub store_bytes {
    my $pid = open2(my $out,my $in,$ENV{SERVITOR_CLI},qw(executor put));
    print {$in} $_[0];
    close $in or die $!;
    my $receipt = <$out>;
    waitpid($pid,0);
    die "put failed" if $?;
    receipt($receipt,'put');
    return decode_json($receipt)->{ref};
}
# The checkpoint is a disposable pointer. Only the ordinary report is
# durable. Lost or incomplete pointers fall back to reading the facts.
sub report {
    my ($name,$dependencies,$build) = @_;
    return store_json($build->({})) if $ENV{PROJECT_REPLAY};
    my $path = ".servitor/$name.checkpoint";
    my $signature = sha256_hex(JSON::PP->new->canonical->ascii->encode($dependencies));
    my $previous = {};
    if (-f $path) {
        my $pointer = eval { decode_json(read_bytes($path)) };
        if (ref($pointer) eq 'HASH' && ($pointer->{signature}//'') eq $signature
                && ($pointer->{ref}//'') =~ /\Asha256:[0-9a-f]{64}\z/) {
            $previous = eval { api(qw(executor get),$pointer->{ref}) } // {};
        }
    }
    my $ref = store_json($build->($previous));
    # The report is already stored. A read-only project can still use it.
    eval {
        my ($fh,$tmp) = tempfile(DIR=>'.servitor',UNLINK=>1);
        print {$fh} encode_json({signature=>$signature,ref=>$ref}) or die $!;
        close $fh or die $!;
        rename $tmp,$path or die $!;
    } or warn "Cannot update $path: $@";
    return $ref;
}
sub emit {
    if (my $log = $ENV{PROJECT_METRICS}) {
        open my $fh,'>>',$log or die $!;
        print {$fh} encode_json(\%stats),"\n" or die $!;
        close $fh or die $!;
    }
    print encode_json({outcome=>$_[0],refs=>$_[1]}),"\n";
}
1;
