#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
$ENV{BOUNDED_VERIFICATION_TEST}='stop';
exec $^X, "$FindBin::Bin/spec-delivery.t" or die $!;
