#!perl

use strict;
use warnings;
use Config;
use POSIX qw(WNOHANG);
use Test::More;

plan skip_all => 'iOS pseudofork support is not enabled'
    unless $^O =~ /darwin-ios/ && $Config::Config{d_pseudofork};

my $child_timeout = 10;

sub read_line_with_timeout {
    my ($reader, $label) = @_;
    my $readable = '';
    my $fd = fileno($reader);
    BAIL_OUT("$label has no readable file descriptor") unless defined $fd;
    vec($readable, $fd, 1) = 1;
    BAIL_OUT("$label timed out waiting for child output")
        unless select($readable, undef, undef, $child_timeout) > 0;
    return <$reader> // '';
}

sub waitpid_with_timeout {
    my ($pid, $label) = @_;
    my $deadline = time + $child_timeout;
    my $waited;
    while (($waited = waitpid($pid, WNOHANG)) == 0 && time < $deadline) {
        select(undef, undef, undef, 0.1);
    }
    if ($waited == 0) {
        kill 'TERM', $pid;
        waitpid($pid, 0);
        BAIL_OUT("$label timed out waiting for child reaping");
    }
    return $waited;
}

my $pid;
my $handler_count = 0;
$SIG{USR1} = sub { ++$handler_count };
my $test_pid = $$;
my $test_logical_pid = ios::logical_pid();
my $harness_pid = getppid();
my $native_pid = ios::native_pid();

ok($test_pid < 0 && $test_pid == $test_logical_pid,
   'test runperl exposes its logical PID');
ok($harness_pid < 0, 'test runperl sees the harness logical parent PID');
ok($native_pid > 0, 'native application PID remains available explicitly');

my $handler_count_before_self_signal = $handler_count;
is(kill('USR1', $$), 1,
   'logical self PID routes to the current managed interpreter');
is($handler_count, $handler_count_before_self_signal + 1,
   'logical self PID reaches the current Perl handler');

SKIP: {
    skip 'iOS process-directed POSIX::raise is not routable to a managed interpreter', 2;

    my $handler_count_before_plain_raise = $handler_count;
    my $plain_raise_result = POSIX::raise('SIGUSR1');
    ok($plain_raise_result, 'POSIX::raise succeeds without pseudofork');
    is($handler_count, $handler_count_before_plain_raise + 1,
       'POSIX::raise reaches the current managed interpreter');
}

is(kill(0, $test_logical_pid), 1,
   'test logical PID resolves to a live interpreter');

my $handler_count_before_logical_signal = $handler_count;
my $self_signal_result = kill 'USR1', $test_logical_pid;
is($self_signal_result, 1,
   'self-directed logical signal succeeds without pseudofork');
is($handler_count, $handler_count_before_logical_signal + 1,
   'self-directed logical signal reaches the current Perl handler');

my $nested_status = system(
    $^X,
    '-e',
    'use ios (); my $handled = 0; $SIG{USR1} = sub { ++$handled }; '
        . 'my $logical_pid = ios::logical_pid(); '
        . 'my $expected_parent = shift; '
        . 'exit($$ < 0 && $$ == $logical_pid && ios::native_pid() > 0 '
        . '&& getppid() == $expected_parent '
        . '&& kill("USR1", $$) == 1 && $handled == 1 ? 0 : 1)',
    '--',
    $test_pid,
);
is($nested_status, 0,
   'nested runperl exposes and signals its logical PID');
is($$, $test_pid, 'test logical PID remains stable after nested runperl');

my @targeted_signal_calls = (
    [ 'builtin symbolic kill', sub { kill 'USR1', $_[0] } ],
    [ 'builtin numeric kill',   sub { kill 30, $_[0] } ],
    [ 'POSIX::kill',            sub { POSIX::kill($_[0], 'SIGUSR1') } ],
);

for my $signal_call (@targeted_signal_calls) {
    my ($label, $send_signal) = @{$signal_call};
    pipe my $reader, my $writer
        or BAIL_OUT("pipe unavailable: $!");

    my $inherited_handler_count = $handler_count;
    $pid = fork();
    if (!defined $pid) {
        BAIL_OUT("fork unavailable: $!");
    }
    elsif ($pid == 0) {
        close $reader;
        syswrite($writer, "ready\n");
        sleep 1;
        syswrite($writer, "child_handler=$handler_count\n");
        close $writer;
        CORE::exit(0);
    }

    close $writer;
    my $ready = read_line_with_timeout($reader, "$label ready report");
    my $send_result = $send_signal->($pid);
    my $report = read_line_with_timeout($reader, "$label handler report");
    close $reader;
    my $waited = waitpid_with_timeout($pid, "$label child");
    my ($child_handler) = $report =~ /child_handler=(\d+)/;

    ok($ready eq "ready\n", "$label child reports ready");
    is($send_result, 1, "$label reports one pseudo-child signaled");
    is($waited, $pid, "$label child is reaped");
    is($child_handler, $inherited_handler_count + 1,
       "$label reaches the child Perl handler once");
}

for my $signal_call (@targeted_signal_calls) {
    my ($label, $send_signal) = @{$signal_call};
    pipe my $reader, my $writer
        or BAIL_OUT("reverse signal fork unavailable: $!");

    my $inherited_handler_count = $handler_count;
    $pid = fork();
    if (!defined $pid) {
        BAIL_OUT("reverse signal fork unavailable: $!");
    }
    elsif ($pid == 0) {
        close $reader;
        sleep 1;
        my $parent_result = $send_signal->(getppid());
        syswrite($writer, "parent_result=$parent_result\n");
        close $writer;
        CORE::exit(0);
    }

    close $writer;
    my $report = read_line_with_timeout($reader, "$label reverse report");
    close $reader;
    my $waited = waitpid_with_timeout($pid, "$label reverse child");
    my ($parent_result) = $report =~ /parent_result=(-?\d+)/;

    ok(defined $parent_result, "$label child reports parent signal result");
    is($parent_result, 1, "$label child-to-parent signal reports success");
    is($waited, $pid, "$label reverse child is reaped");
    is($handler_count, $inherited_handler_count + 1,
       "$label child-to-parent signal reaches the parent Perl handler once");
}

for my $signal (qw(HUP INT QUIT TERM TSTP ALRM VTALRM USR2)) {
    SKIP: {
    skip 'iOS has no job-control terminal for SIGTSTP delivery', 4
        if $^O =~ /darwin-ios/ && $signal eq 'TSTP';

    pipe my $reader, my $writer
        or BAIL_OUT("pipe unavailable: $!");

    my $handled = 0;
    local $SIG{$signal} = sub { ++$handled };
    $pid = fork();
    if (!defined $pid) {
        BAIL_OUT("fork unavailable: $!");
    }
    elsif ($pid == 0) {
        close $reader;
        syswrite($writer, "ready\n");
        sleep 1;
        syswrite($writer, "handled=$handled\n");
        close $writer;
        CORE::exit(0);
    }

    close $writer;
    my $ready = read_line_with_timeout($reader, "SIG$signal ready report");
    my $send_result = kill $signal, $pid;
    my $report = read_line_with_timeout($reader, "SIG$signal handler report");
    close $reader;
    my $waited = waitpid_with_timeout($pid, "SIG$signal child");
    my ($child_handled) = $report =~ /handled=(\d+)/;

    is($ready, "ready\n", "SIG$signal child reports ready");
    is($send_result, 1, "SIG$signal reports one pseudo-child signaled");
    is($waited, $pid, "SIG$signal child is reaped");
    is($child_handled, 1, "SIG$signal reaches the child Perl handler once");
    }
}

SKIP: {
    skip 'native alarm is process-global and has no logical-interpreter delivery guarantee', 1;

    my $alarmed = 0;
    local $SIG{ALRM} = sub { ++$alarmed };
    alarm 1;
    my $deadline = time + 3;
    1 while !$alarmed && time < $deadline;
    alarm 0;
    is($alarmed, 1,
       'process alarm reaches the active managed Perl interpreter');
}

SKIP: {
    skip 'iOS process-directed POSIX::raise is not routable to a managed interpreter', 2;

    my $handler_count_before_current_raise = $handler_count;
    my $current_raise_result = POSIX::raise('SIGUSR1');
    ok($current_raise_result, 'POSIX::raise succeeds');
    is($handler_count, $handler_count_before_current_raise + 1,
       'POSIX::raise reaches the current Perl handler');
}

diag join ' ',
    "current_handler=$handler_count";

done_testing();
