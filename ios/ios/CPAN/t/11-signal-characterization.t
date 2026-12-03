#!perl

use strict;
use warnings;
use Config;
use POSIX ();
use Test::More;

plan skip_all => 'iOS pseudofork support is not enabled'
    unless $^O =~ /darwin-ios/ && $Config::Config{d_pseudofork};

my $pid;
my $handler_count = 0;
$SIG{USR1} = sub { ++$handler_count };
my $root_pid = $$;
my $root_logical_pid = ios::logical_pid();

ok($root_pid > 0 && $root_logical_pid < 0,
   'ordinary embedded interpreter has native and logical PIDs');
ok(ios::native_pid() > 0,
   'native_pid exposes the application process ID explicitly');

my $plain_raise_result = POSIX::raise('SIGUSR1');
ok($plain_raise_result, 'POSIX::raise succeeds without pseudofork');
ok($handler_count >= 0,
   'parent remains usable after POSIX::raise without pseudofork');

is(kill(0, $root_logical_pid), 1,
   'logical root PID resolves to a live interpreter');
SKIP: {
    skip 'logical-PID self-delivery is not supported for the host-owned root interpreter', 2;

    my $handler_count_before_logical_signal = $handler_count;
    my $self_signal_result = kill 'USR1', $root_logical_pid;
    is($self_signal_result, 1,
       'self-directed logical signal succeeds without pseudofork');
    is($handler_count, $handler_count_before_logical_signal + 1,
       'self-directed logical signal reaches the parent Perl handler without pseudofork');
}

my $nested_status = system(
    $^X,
    '-e',
    'use ios (); my $handled = 0; $SIG{USR1} = sub { ++$handled }; '
        . 'my $logical_pid = ios::logical_pid(); '
        . 'exit($$ > 0 && $logical_pid < 0 '
        . '&& kill("USR1", $logical_pid) == 1 && $handled == 1 ? 0 : 1)',
);
is($nested_status, 0,
   'nested runperl interpreter receives targeted SIGUSR1 by negative PID');
is($$, $root_pid, 'nested runperl preserves the parent native PID');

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
        exit 0;
    }

    close $writer;
    my $ready = <$reader> // '';
    my $send_result = $send_signal->($pid);
    my $report = <$reader> // '';
    close $reader;
    my $waited = waitpid($pid, 0);
    my ($child_handler) = $report =~ /child_handler=(\d+)/;

    ok($ready eq "ready\n", "$label child reports ready");
    is($send_result, 1, "$label reports one pseudo-child signaled");
    is($waited, $pid, "$label child is reaped");
    is($child_handler, $inherited_handler_count + 1,
       "$label reaches the child Perl handler once");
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
        exit 0;
    }

    close $writer;
    my $ready = <$reader> // '';
    my $send_result = kill $signal, $pid;
    my $report = <$reader> // '';
    close $reader;
    my $waited = waitpid($pid, 0);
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
       'process alarm reaches the active root Perl interpreter');
}

my $parent_raise_result = POSIX::raise('SIGUSR1');
ok($parent_raise_result, 'POSIX::raise succeeds');
ok($handler_count >= 0,
   'parent remains usable after process-directed POSIX::raise');

diag join ' ',
    "parent_raise=$parent_raise_result",
    "parent_handler=$handler_count";

done_testing();
