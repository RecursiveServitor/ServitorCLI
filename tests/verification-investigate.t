#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_DIAGNOSIS}='investigate';
exec $^X, "$FindBin::Bin/verification-decisions.t" or die $!;
