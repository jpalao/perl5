use strict;
use warnings;
use Config;
use Test::More;

plan skip_all => 'iOS-only platform detection test'
    unless $^O =~ /darwin-ios/;

require ios;

my $flags = join ' ',
    map { $Config::Config{$_} // '' } qw(ccflags ldflags);

ok(length $flags, 'compiler and linker flags are available');
like($flags, qr/(?:iphone|ios|tvos|watchos).*version-min=/i,
    'platform deployment flag is present');

my $expected = $flags =~ /simulator/i ? 1 : 0;
is(ios::is_simulator(), $expected,
    'is_simulator agrees with the configured platform flags');

done_testing();
