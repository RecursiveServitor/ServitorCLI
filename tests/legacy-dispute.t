#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_RENAMED_DELIVERY}=1;
$ENV{SERVITOR_LEGACY_DISPUTE}=1;
exec $^X, "$FindBin::Bin/contradictory-delivery.t" or die $!;
