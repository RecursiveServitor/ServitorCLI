#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_DIAGNOSIS}='revise';
exec $^X, "$FindBin::Bin/verification-decisions.t" or die $!;
