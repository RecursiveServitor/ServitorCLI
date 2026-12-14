package Project;
use strict;
use warnings;
use JSON::PP;
use IPC::Open2;
use Exporter 'import';
our @EXPORT = qw(read_bytes save_bytes api store_json store_bytes emit);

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
    return decode_json($receipt)->{ref};
}
sub emit {
    print encode_json({outcome=>$_[0],refs=>$_[1]}),"\n";
}
1;
