use strict;
use warnings;
use Test::More;

plan skip_all => 'iOS piped-open behavior' unless $^O =~ /darwin-ios/;
require Errno;

my ($opened, $open_errno);
{
    local $! = 0;
    my $pid = open my $pipe, '|-';
    if (defined $pid && $pid == 0) {
        local $/;
        my $input = <STDIN>;
        CORE::exit(defined $input && $input eq "ping\n" ? 0 : 1);
    }
    diag("write pipe open failed: errno=" . (0 + $!) . " ($!)")
        unless defined $pid;
    ok(defined $pid, 'fork-only write pipe opens');
    if (defined $pid) {
        print {$pipe} "ping\n";
        ok(close $pipe, 'closing write pipe waits for child');
        is($? >> 8, 0, 'write-pipe child received stdin');
    }
}

{
    local $! = 0;
    my $pid = open my $pipe, '-|';
    if (defined $pid && $pid == 0) {
        print "pong\n";
        CORE::exit(0);
    }
    diag("read pipe open failed: errno=" . (0 + $!) . " ($!)")
        unless defined $pid;
    ok(defined $pid, 'fork-only read pipe opens');
    if (defined $pid) {
        {
            local $/;
            is(<$pipe>, "pong\n", 'read pipe receives child stdout and EOF');
        }
        ok(close $pipe, 'closing read pipe waits for child');
        is($? >> 8, 0, 'read-pipe child exited successfully');
    }
}

{
    local $! = 0;
    $opened = open my $pipe, 'ignored command |';
    $open_errno = 0 + $!;
}
ok(!$opened, 'single-string piped open is unsupported');
is($open_errno, Errno::ENOSYS(), 'single-string piped open sets ENOSYS');

{
    local $! = 0;
    $opened = open my $pipe, '-|', 'ignored command', 'argument';
    $open_errno = 0 + $!;
}
ok(!$opened, 'list-form piped open is unsupported');
is($open_errno, Errno::ENOSYS(), 'list-form piped open sets ENOSYS');

done_testing();
