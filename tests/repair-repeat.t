#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{SERVITOR_REPAIR_TEST}='repeat';
exec $^X, "$FindBin::Bin/renamed-delivery.t" or die $!;
