#!./perl -w

# run Porting/bench.pl's selftest

use strict;

chdir '..' if -f 'test.pl' && -f 'thread_it.pl';
require './t/test.pl';

if ($^O =~ /darwin-ios/) {
    system "$^X -I. -MTestInit Porting/bench.pl --action=selftest";
} else {
    exec $^X, qw(-I. -MTestInit Porting/bench.pl --action=selftest);
    die "$^X: $!";
}
