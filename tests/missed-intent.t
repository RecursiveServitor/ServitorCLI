#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_MISSED_INTENT}=1;
exec $^X, "$FindBin::Bin/intent-delivery.t" or die $!;
