#!perl

use strict;
use warnings;
use Config;
use Errno qw(ESRCH);
use Test::More;
use ios ();
use threads;

plan skip_all => 'iOS pseudofork support is not enabled'
    unless $^O =~ /darwin-ios/ && $Config::Config{d_pseudofork};

my $test_pid = $$;
my $test_logical_pid = ios::logical_pid();
my $harness_pid = getppid();
ok($test_pid < 0 && $test_pid == $test_logical_pid,
   'test runperl exposes its logical process PID');
ok(ios::native_pid() > 0,
   'native application PID remains available explicitly');
ok($harness_pid < 0, 'test runperl sees the harness logical parent PID');
is(kill(0, $harness_pid), 1, 'harness logical parent PID is live');

my $ithread_identity = threads->create(
    sub { return [$$, getppid(), ios::logical_pid()] }
)->join();
is_deeply(
    $ithread_identity,
    [$test_pid, $harness_pid, $test_pid],
    'ithread inherits its owning logical process identity',
);

my $nested_status = system(
    $^X,
    '-e',
    'use ios (); my $handled = 0; $SIG{USR2} = sub { ++$handled }; '
        . 'my $logical_pid = ios::logical_pid(); '
        . 'my $expected_parent = shift; '
        . 'exit($$ < 0 && $$ == $logical_pid && ios::native_pid() > 0 '
        . '&& getppid() == $expected_parent '
        . '&& kill("USR2", $$) == 1 && $handled == 1 ? 0 : 1)',
    '--',
    $test_pid,
);
is($nested_status, 0,
   'nested runperl sees the test logical parent and receives user SIGUSR2');

my $pid = fork();
if (!defined $pid) {
    BAIL_OUT("fork unavailable: $!");
}
elsif ($pid == 0) {
    exit(getppid() == $test_logical_pid ? 0 : 1);
}
is(waitpid($pid, 0), $pid, 'waits for child checking its logical parent');
is($? >> 8, 0,
   'first-level pseudofork child sees the test logical PID as parent');

$pid = fork();
if (!defined $pid) {
    BAIL_OUT("nested fork unavailable: $!");
}
elsif ($pid == 0) {
    my $logical_parent_pid = $$;
    my $nested_pid = fork();
    exit 2 if !defined $nested_pid;
    if ($nested_pid == 0) {
        exit(getppid() == $logical_parent_pid ? 0 : 1);
    }
    my $waited = waitpid($nested_pid, 0);
    exit($waited == $nested_pid && $? == 0 ? 0 : 3);
}
is(waitpid($pid, 0), $pid, 'waits for nested logical-parent check');
is($? >> 8, 0, 'nested pseudofork child sees its immediate logical parent PID');

pipe my $reader, my $writer
    or BAIL_OUT("pipe unavailable: $!");
$pid = fork();
if (!defined $pid) {
    BAIL_OUT("pipe probe fork unavailable: $!");
}
elsif ($pid == 0) {
    close $reader;
    syswrite($writer, "ready\n");
    exit 0;
}

close $writer;
is(<$reader>, "ready\n", 'pipe probe child reports ready');
close $reader;
is(waitpid($pid, 0), $pid, 'pipe probe child is reaped');
is($? >> 8, 0, 'pipe probe child exits normally');

pipe my $termination_reader, my $termination_writer
    or BAIL_OUT("pipe unavailable: $!");
$pid = fork();
if (!defined $pid) {
    BAIL_OUT("termination fork unavailable: $!");
}
elsif ($pid == 0) {
    close $termination_reader;
    syswrite($termination_writer, "ready\n");
    1 while 1;
}

close $termination_writer;
is(<$termination_reader>, "ready\n", 'termination target reports ready');
close $termination_reader;
ok(ios::terminate($pid), 'typed termination request is accepted');
is(waitpid($pid, 0), $pid, 'terminated child is reaped');
is($? >> 8, 0, 'typed termination follows normal zero-status teardown');

$! = 0;
ok(!ios::terminate($pid), 'reaped logical PID rejects a stale termination request');
is(0 + $!, ESRCH, 'stale termination request reports ESRCH');

done_testing();
