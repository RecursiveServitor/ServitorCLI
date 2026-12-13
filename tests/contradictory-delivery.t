#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_CONTRADICTORY_DELIVERY}=1;
exec $^X, "$FindBin::Bin/intent-delivery.t" or die $!;
