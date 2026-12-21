#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{BOUNDED_VERIFICATION_TEST}='1';
exec $^X, "$FindBin::Bin/spec-delivery.t" or die $!;
