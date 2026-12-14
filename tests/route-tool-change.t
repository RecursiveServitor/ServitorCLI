#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use RouteProject;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use Project;

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{SERVITOR_CLI};
chdir $dir or die $!;
install_routes();

sub stored_source {
    open my $pipe,'-|',$ENV{SERVITOR_CLI},qw(executor get),$_[0] or die $!;
    local $/;
    my $bytes = <$pipe>;
    close $pipe or die 'missing tool';
    return $bytes;
}

journey('east','H');
my (undef,$original,$advice) = journey('west','P');
is($original->{method},'astar','initial comparison chose A*');
my $source = read_bytes('Search.pm');
is(stored_source($original->{tool}),$source,'original benchmark identifies exact source');

# Add a diagnostic field. A deterministic test hook switches the path
# during module compilation, after the executor has opened this version.
my $updated = $source;
$updated =~ s/return \{method=>/return {diagnostic=>'v2',method=>/ or die 'missing search output';
$updated .= <<'HOOK';
BEGIN {
    if (-e 'pending.pm') {
        rename 'pending.pm','Search.pm' or die $!;
    }
}
HOOK
save_bytes('Search.pm',$updated);
my ($changed,$new_report) = journey('changed','H',$advice);
ok(!exists $changed->{advice},'no automatic reuse after replacement');
is($changed->{considered},$advice,'records superseded recommendation');
is(stored_source($changed->{tool}),$updated,'replacement bytes preserved');
my $fresh = artifact($changed->{comparison});
is($fresh->{tool},$changed->{tool},'new implementation compared before use');
is($fresh->{trials}{astar}{H}{route}{diagnostic},'v2','fresh trial actually ran');
is_deeply($fresh->{trials},$new_report->{trials},'survey invalidated old tool checkpoint');
is($changed->{route}{method},$fresh->{method},'trip followed fresh recommendation');

# Only this project file allows carrying the old recommendation forward.
my $rule = {advice=>$advice,replacement=>$changed->{tool},reason=>'Diagnostic field only'};
save_bytes('.servitor/compatibility.json',encode_json($rule));
my $broken = $source;
$broken =~ s/return \$cost\{\$node\} \+ \$h/return \$h/ or die 'missing A* score';
save_bytes('pending.pm',$broken);
my ($active,$later) = journey('overlap','P',$advice);
is(read_bytes('Search.pm'),$broken,'path replaced during the visit');
is($active->{advice},$advice,'matching project judgment permits reuse');
is_deeply(artifact($active->{compatibility}),$rule,'exact compatibility judgment retained');
is($active->{reason},$rule->{reason},'reuse explanation');
ok(!exists $active->{comparison},'no duplicate trial for compatible implementation');
is($active->{route}{diagnostic},'v2','in-flight visit finished on captured implementation');
is($active->{tool},$changed->{tool},'trip cites implementation loaded before replacement');
is(stored_source($later->{tool}),$broken,'next observer captured new bytes');
ok(!$later->{trials}{astar}{H}{valid},'new implementation makes A* suboptimal');
is($later->{method},'dijkstra','survey revises the recommendation');

my ($revised) = journey('revised','H',$advice);
is($revised->{tool},$later->{tool},'new trip runs the current local tool');
ok(!exists $revised->{advice},'old compatibility does not extend to another replacement');
is($revised->{route}{method},'dijkstra','fresh trial displaced old A* choice');
is($revised->{route}{cost},4,'minimum cost preserved');
is_deeply(artifact($advice),$original,'original report remains unchanged');
is(stored_source($original->{tool}),$source,'original source remains available');
is_deeply(artifact($active->{compatibility}),$rule,'previous judgment remains inspectable');
is(scalar rows(qw(workflow decision list)),0,'no operator intervention');
done_testing;
