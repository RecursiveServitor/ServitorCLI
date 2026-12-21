#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{BOUNDED_VERIFICATION_TEST}='ordinary';
$ENV{BOUNDED_CUSTOM_ROUTE}=1;
exec $^X, "$FindBin::Bin/spec-delivery.t" or die $!;
