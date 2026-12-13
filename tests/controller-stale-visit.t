#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;

my $tmp = tempdir(CLEANUP=>1);
local $ENV{TEST_CLI} = "$FindBin::Bin/../bin/servitor";
local $ENV{TEST_SQLITE} = (grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH})[0] // die "sqlite3 missing\n";
chdir $tmp or die $!;
system('git','init','-q') == 0 or die "git init failed\n";

sub cli {
    open my $fh,'-|',$ENV{TEST_CLI},@_ or die $!;
    my @out = <$fh>;
    close $fh or die "@_ failed\n";
    return map { decode_json($_) } @out;
}

# Interleave a real transition after the instance scan, before policy lookup.
# The workflow process inherits the original sqlite executable to avoid recursion.
open my $shim,'>',"sqlite3" or die $!;
print {$shim} <<'SHIM';
#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp;
my $sqlite = $ENV{TEST_SQLITE};
if ($ARGV[-1] =~ m{/servitor\.sqlite3\z}) {
    local $/;
    my $sql = <STDIN>;
    my $id = $ENV{TEST_VISIT};
    if ($sql =~ /SELECT policy FROM instance_policy .*instance='\Q$id\E'/) {
        local $ENV{PATH} = $ENV{ORIGINAL_PATH};
        open my $fh,'-|',$ENV{TEST_CLI},'workflow','transition','apply','--id',$id,
            '--expected',0,'--operation-id',"cancel-$id",'--name','cancel','--ref','reason=operator' or die $!;
        my $receipt = <$fh>;
        close $fh or die "Cancel failed\n";
    }
    my $input = File::Temp->new;
    print {$input} $sql or die $!;
    seek($input,0,0) or die $!;
    open STDIN,'<&',$input or die $!;
    unlink "$input" or die $!;
}
exec {$sqlite} $sqlite,@ARGV or die $!;
SHIM
close $shim or die $!;
chmod 0700,'sqlite3' or die $!;

for my $id (qw(valid invalid)) {
    local $ENV{XDG_STATE_HOME} = "$tmp/state-$id";
    cli('workflow','definition','publish','--id','delivery','--expected',0,
        '--file',"$FindBin::Bin/../docs/delivery-workflow.json");
    cli('workflow','instance','start','--id',$id,'--definition','delivery','--revision',1);
    open my $policy,'>',"policy.json" or die $!;
    print {$policy} encode_json($id eq 'valid' ? {definition=>'delivery',states=>{
        specification=>{executor=>'/bin/true',outcomes=>{ok=>'publish_spec'}}
    }} : {});
    close $policy or die $!;
    {
        local $ENV{TEST_VISIT} = $id;
        local $ENV{ORIGINAL_PATH} = $ENV{PATH};
        local $ENV{PATH} = "$tmp:$ENV{PATH}";
        cli('step','--policy','policy.json');
    }
    my ($visit) = cli('workflow','instance','show','--id',$id);
    is($visit->{sequence},1,"$id policy lookup raced with cancellation");
    is_deeply([cli('action','list','--instance',$id)],[],"$id policy left no stale action or blocker");
}
chdir '/' or die $!;
done_testing();
