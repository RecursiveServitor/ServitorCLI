#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;

# Run the identical Work, disagreement, retry and real Git cases with new labels.
$ENV{SERVITOR_RENAME_ADMISSION} = 1;
exec $^X, "$FindBin::Bin/admission.t" or die $!;
