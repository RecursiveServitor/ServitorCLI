package Selector;
use strict;
use warnings;
use File::Temp qw(tempdir);
use JSON::PP;
use Project;

sub choose {
    my ($model,$prompt,$options,$callers) = @_;
    my $json = JSON::PP->new->canonical->ascii;
    my $dir = tempdir(CLEANUP=>1);
    my $work = tempdir(DIR=>$dir);
    my $item = {type=>'object',additionalProperties=>JSON::PP::false,required=>[qw(choice reason)],
        properties=>{choice=>{type=>'string',enum=>[sort @$options]},reason=>{type=>'string'}}};
    save_bytes("$dir/schema",$json->encode({type=>'object',additionalProperties=>JSON::PP::false,
        properties=>{map { $_=>$item } @$callers},required=>$callers}));
    local %ENV = map { $_=>$ENV{$_} } grep { defined $ENV{$_} } qw(HOME USER PATH CODEX_HOME LANG);
    my $pid = open my $in,'|-';
    die $! unless defined $pid;
    unless ($pid) {
        chdir $work or die $!;
        open STDOUT,'>',"$dir/log" or die $!;
        exec 'timeout','150','codex','-a','never','exec','--ignore-user-config',
            '--ephemeral','--sandbox','read-only','--skip-git-repo-check',
            '-m',$model,'-c','model_reasoning_effort="low"',
            '--output-schema',"$dir/schema",'-o',"$dir/answer",'-' or die $!;
    }
    print {$in} $prompt or die $!;
    close $in or die "provider failed: $?";
    return decode_json(read_bytes("$dir/answer"));
}

1;
