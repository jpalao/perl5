#!perl

use strict;
use warnings;
use Config;
use Test::More;
use ios ();

plan skip_all => 'iOS pseudofork support is not enabled'
    unless $^O =~ /darwin-ios/ && $Config::Config{d_pseudofork};

my $logical_pid = ios::logical_pid();

ok($$ < 0, 'managed interpreter exposes a negative logical PID');
is($$, $logical_pid, 'Perl $$ matches ios::logical_pid');
ok(ios::native_pid() > 0, 'native application PID remains positive');

my $handled = 0;
$SIG{USR1} = sub { ++$handled };
is(kill('USR1', $$), 1, 'logical self-signal is accepted');
is($handled, 1, 'logical self-signal reaches the current interpreter');

done_testing();
