#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Test::More;
use StateDB ();

my $dir = tempdir(CLEANUP=>1);
my $db = "$dir/sample.db";
StateDB::transaction($db,"CREATE TABLE sample (body TEXT); INSERT INTO sample VALUES ('initial');");
my $sql = "SELECT body FROM sample;";
my $before = StateDB::query($db,$sql,1);
is_deeply($before,[{body=>'initial'}],'ordinary lookup');

# A read-only visit may have no scratch space, including /tmp. Simulate
# the failure inside this process without changing the host's permissions.
{
    no warnings 'redefine';
    local *File::Temp::new = sub { die "scratch unavailable\n" };
    is_deeply(StateDB::query($db,$sql,1),$before,'no temporary file needed for reads');
    my $value = 'a' x 300_000;
    is(length(StateDB::query($db,"SELECT '$value' AS body;",1)->[0]{body}),length $value,
        'SQL input and output can both exceed the command line limit');
    eval { StateDB::query($db,"SELECT * FROM absent;",1) };
    like($@,qr/no such table: absent/,'SQLite diagnostics survive');
    eval { StateDB::query($db,"DELETE FROM sample;",1) };
    like($@,qr/readonly database/,'read-only flag still enforced');
    eval { StateDB::transaction($db,"DELETE FROM sample;") };
    like($@,qr/scratch unavailable/,'write path unchanged');
    is_deeply(StateDB::query($db,$sql,1),$before,'failed queries leave stored values intact');
}
done_testing();
