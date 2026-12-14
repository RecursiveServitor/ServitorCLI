#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use DeliveryAdmission ();

sub child {
    my ($id,@resources) = @_;
    return {id=>$id,sequence=>4,refs=>{resources=>encode_json(\@resources)}};
}
sub action {
    my ($child,$state,%fields) = @_;
    return {instance=>$child->{id},sequence=>$child->{sequence},state=>$state,%fields};
}
my $a = child('a','db','cache');
my $b = child('b','cache','index');
my $c = child('c','queue');
my $snapshot = DeliveryAdmission::snapshot([$a],[]);
ok(!DeliveryAdmission::available($snapshot,$b,2),'one common resource excludes work before action preparation');
ok(!DeliveryAdmission::available($snapshot,$c,1),'visit reserves capacity before action preparation');
ok(DeliveryAdmission::available($snapshot,$c,2),'independent work can use spare capacity');

for my $state (qw(failed admission_wait recovery_blocked recovery_decision recovery_queued prepared)) {
    my $held = DeliveryAdmission::snapshot([$a],[action($a,$state,retrying=>1)]);
    ok(DeliveryAdmission::available($held,$c,1),"$state releases worker capacity");
    ok(!DeliveryAdmission::available($held,$b,2),"$state retains exclusive resources");
    ok(DeliveryAdmission::available($held,$a,1),"$state can resume its own claim");
    my $full = DeliveryAdmission::snapshot([$a,$c],[action($a,$state,retrying=>1)]);
    ok(!DeliveryAdmission::available($full,$a,1),"$state must reacquire a worker");
}
for my $state (qw(reassigning admission_reclaim launch_requested running prepared recovery_running recovery_queued)) {
    my $busy = DeliveryAdmission::snapshot([$a],[action($a,$state,dispatched=>1)]);
    ok(DeliveryAdmission::available($busy,$a,1),"$state transfers its slot without double counting");
    ok(!DeliveryAdmission::available($busy,$c,1),"$state consumes a worker");
    ok(!DeliveryAdmission::available($busy,$b,2),"$state excludes other owners");
}
my $old = DeliveryAdmission::snapshot([$a],[action($a,'failed',sequence=>3)]);
ok(!DeliveryAdmission::available($old,$c,1),'prior visit cannot release the current slot');

my @queued = map { action($_,'prepared',retrying=>1,restored=>1) } ($a,$b);
my $both = DeliveryAdmission::snapshot([$a,$b],\@queued);
ok(DeliveryAdmission::available($both,$a,1),'compensating visits do not deadlock each other');
for my $first ($a,$b) {
    my $second = $first == $a ? $b : $a;
    my @actions = (action($first,'handoff_registered'),action($second,'prepared',retrying=>1,restored=>1));
    for my $order ([$first,$second],[$second,$first]) {
        my $next = DeliveryAdmission::snapshot($order,\@actions);
        ok(!DeliveryAdmission::available($next,$second,2),'after one admission the other waits even with capacity');
        ok(DeliveryAdmission::available($next,$first,1),'waiting retry cannot stall the admitted owner');
    }
}
done_testing();
