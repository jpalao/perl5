#!perl

use strict;
use warnings;
use Config;
use Errno qw(ESRCH);
use Test::More;
use threads;
use ios ();

plan skip_all => 'iOS pseudofork support is not enabled'
    unless $^O =~ /darwin-ios/ && $Config::Config{d_pseudofork};

my $logical_pid = ios::logical_pid();

ok($$ < 0, 'managed interpreter exposes a negative logical PID');
is($$, $logical_pid, 'Perl $$ matches ios::logical_pid');
ok(ios::native_pid() > 0, 'native application PID remains positive');

my $logical_parent_pid = getppid();
my @ithread_identity = threads->create(
    sub { return ($$, getppid(), ios::logical_pid()) }
)->join();
is_deeply(
    \@ithread_identity,
    [$logical_pid, $logical_parent_pid, $logical_pid],
    'ithread inherits its owning logical process identity',
);

my $handled = 0;
$SIG{USR1} = sub { ++$handled };
is(kill('USR1', $$), 1, 'logical self-signal is accepted');
is($handled, 1, 'logical self-signal reaches the current interpreter');

pipe my $reader, my $writer
    or BAIL_OUT("pipe unavailable: $!");
my $termination_pid = fork();
if (!defined $termination_pid) {
    BAIL_OUT("termination fork unavailable: $!");
}
elsif ($termination_pid == 0) {
    close $reader;
    syswrite($writer, "ready\n");
    1 while 1;
}

close $writer;
is(<$reader>, "ready\n", 'termination target reports ready');
close $reader;
ok(ios::terminate($termination_pid), 'typed termination request is accepted');
is(waitpid($termination_pid, 0), $termination_pid,
   'terminated interpreter is reaped');
is($? >> 8, 0, 'typed termination follows normal zero-status teardown');

$! = 0;
ok(!ios::terminate($termination_pid),
   'reaped logical PID rejects a stale termination request');
is(0 + $!, ESRCH, 'stale termination request reports ESRCH');

done_testing();
