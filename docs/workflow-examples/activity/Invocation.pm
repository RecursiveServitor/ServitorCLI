package Invocation;
use strict;
use warnings;
use Project;
use JSON::PP;

sub begin {
    my ($request) = @_;
    my $refs = $request->{refs};
    my $id = $request->{launch_id};
    die 'invalid attempt' unless $id =~ /\A[0-9a-f-]{36}\z/;
    my $dir = ".servitor/attempts/$id";
    mkdir $dir or die $!;
    return sub {
        my ($outcome,$outputs) = @_;
        save_bytes("$dir/pending",encode_json({attempt=>$id,inputs=>$refs,
            result=>{outcome=>$outcome,refs=>$outputs}}));
        rename "$dir/pending","$dir/completed.json" or die $!;
        emit($outcome,$outputs);
        exit;
    };
}
1;
