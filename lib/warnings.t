#!./perl

chdir 't' if -d 't';
@INC = ( '.', '../lib' );

BEGIN { require './test.pl'; }

plan( skip_all => 'warnings subprocess fixtures are not stable in the iOS embedded runner' )
    if $^O eq 'darwin-ios';

our $UTF8 = (${^OPEN} || "") =~ /:utf8/;
require "../t/lib/common.pl";
