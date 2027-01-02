package ios;

BEGIN {
    die "ios.pm is only available on iOS and watchOS\n"
        if $^O !~ /darwin-ios/ && !$ENV{PERL_APPLEWATCH};

    *CORE::GLOBAL::readpipe = sub {
        my $list_context = wantarray;
        my ($code, $result);
        my $command = "@_";
        if (${^TAINT}) {
            # Native popen skips the environment check for the fork-only form.
            my $check_environment = $command ne '-';
            my $warn_bits = (caller 0)[9];
            my $offset = $warnings::Offsets{taint};
            $offset = $warnings::Offsets{all}
                if defined $warn_bits && length($warn_bits) <= ($offset >> 3);
            # Run the XS checks with the caller's taint-warning settings.
            if (defined $warn_bits && vec($warn_bits, $offset + 1, 1)) {
                use warnings FATAL => 'taint';
                CBCheckReadpipeTaint($command, $check_environment);
            } elsif (!defined $warn_bits || vec($warn_bits, $offset, 1)) {
                use warnings 'taint';
                CBCheckReadpipeTaint($command, $check_environment);
            } else {
                no warnings 'taint';
                CBCheckReadpipeTaint($command, $check_environment);
            }
        }
        eval {
            ($code, $result) = exec_cli(getcwd(), $command)
        };
        if ($@ ne '') {
            warn $@;
            $result = $@;
        }
        $? = defined $code ? $code : -1;
        return $list_context ? () : undef if !defined $code || $code == -1;
        CBTaintReadpipeResult($result) if ${^TAINT} && defined $result;
        if ($list_context && defined $result) {
            return _readpipe_records($result);
        }
        return $result;
    };
}

use strict;
use warnings;
use Config;

require Exporter;
our @ISA = qw(Exporter);
our $VERSION = '0.0.1';

our @methods = (
    'is_simulator',
    'logical_pid',
    'native_pid',
    'terminate',
    'capture_test',
    'exec_perl_capture',
    'exec_perl',
    'exec_test',
    'make',
    'yield',
    'cat',
);

our @EXPORT = @methods;
our @EXPORT_OK = @methods;

# Accept the current embedded executable and conventional runner executable names.
my $current_runner_name = $^X // '';
$current_runner_name =~ s{.*/}{};
my $current_runner_name_pattern = length $current_runner_name
    ? quotemeta($current_runner_name)
    : '(?!)';
my $PERL_RUNNER_NAME = qr/(?:perl(?:5(?:\.\d+)*)?|harness|[A-Za-z0-9_.-]+-runner(?:-extension)?|$current_runner_name_pattern)/;

sub is_simulator {
    my $flags = join ' ', map { $Config{$_} // '' } qw(ccflags ldflags);
    return $flags =~ /simulator/i ? 1 : 0;
}

require XSLoader;
XSLoader::load('ios', $VERSION);
CBInit();

sub _require {
    my ($module) = @_;
    no warnings 'redefine';
    local *CORE::GLOBAL::require;
    return require $module;
}

sub Dumper {
    _require('Data/Dumper.pm');
    return Data::Dumper::Dumper(@_);
}

sub abs_path {
    _require('Cwd.pm');
    return Cwd::abs_path(@_);
}

sub _chdir {
    _require('Cwd.pm');
    return Cwd::chdir(@_);
}

sub getcwd {
    _require('Cwd.pm');
    return Cwd::getcwd();
}

sub basename {
    _require('File/Basename.pm');
    return File::Basename::basename(@_);
}

sub copy {
    _require('File/Copy.pm');
    return File::Copy::copy(@_);
}

sub move {
    _require('File/Copy.pm');
    return File::Copy::move(@_);
}

sub remove_tree {
    _require('File/Path.pm');
    return File::Path::remove_tree(@_);
}

sub make_path {
    _require('File/Path.pm');
    return File::Path::make_path(@_);
}

# Split a command line into words using POSIX sh quoting rules.
# Returns an empty list for unbalanced quotes or a trailing backslash.
sub _shell_words {
    my ($line) = @_;
    my (@words, $word);
    while (1) {
        if ($line =~ /\G\s+/gc) {
            push @words, $word if defined $word;
            undef $word;
        } elsif ($line =~ /\G\z/gc) {
            last;
        } elsif ($line =~ /\G'([^']*)'/gc) {
            $word .= $1;
        } elsif ($line =~ /\G"((?:[^"\\]|\\.)*)"/gcs) {
            (my $quoted = $1) =~ s/\\([\$`"\\\n])/$1 eq "\n" ? '' : $1/ge;
            $word .= $quoted;
        } elsif ($line =~ /\G\\(.)/gcs) {
            $word .= $1 if $1 ne "\n";
        } elsif ($line =~ /\G([^\s'"\\]+)/gc) {
            $word .= $1;
        } else {
            return;
        }
    }
    push @words, $word if defined $word;
    return @words;
}

our $DEBUG = 0;

our $capture = 1;

sub _readpipe_records {
    my ($output) = @_;
    return ($output) if !defined $/ || ref $/ || $/ eq '';

    my @records;
    my $offset = 0;
    while ((my $end = index($output, $/, $offset)) >= 0) {
        $end += length $/;
        push @records, substr($output, $offset, $end - $offset);
        $offset = $end;
    }
    push @records, substr($output, $offset) if $offset < length $output;
    return @records;
}

use constant DARWIN_O_WRONLY => 0x0001;
use constant DARWIN_O_CREAT => 0x0200;

my $json;
sub _json {
    _require('JSON/PP.pm');
    $json ||= JSON::PP->new->convert_blessed(1);
    return $json;
}

sub _stdin_bytes_base64 {
    my ($bytes) = @_;
    return undef if !defined $bytes;
    _require('MIME/Base64.pm');
    return MIME::Base64::encode_base64($bytes, '');
}

sub _decode_runperl_stdin {
    my ($stdin) = @_;
    return undef if !defined $stdin;

    $stdin =~ s{\\(0|n|r|\\)}{
        $1 eq '0' ? "\0" :
        $1 eq 'n' ? "\n" :
        $1 eq 'r' ? "\r" :
        "\\"
    }eg;
    return $stdin;
}

sub _request_stdin_bytes_base64 {
    my ($req) = @_;
    my $bytes = exists $req->{stdin_bytes}
        ? $req->{stdin_bytes}
        : $req->{stdin};
    $bytes = _decode_runperl_stdin($bytes)
        if !exists $req->{stdin_bytes};
    return _stdin_bytes_base64($bytes);
}


sub check_error {
  my ($error) = @_;
  warn "ios error: $error" if $error;
}

sub yield {
  CBYield(shift);
}

sub _perl_switches_with_environment {
        my ($switches) = @_;
        my @result = @{$switches || []};

        if ($^O =~ /darwin-ios/) {
            my $index = @result && $result[0] =~ /^-[Tt]\z/ ? 1 : 0;
            my @preloads = grep {
                my $preload = $_;
                !grep { /^\Q$preload\E(?:=|\z)/ } @result;
            } grep { defined } (
                $DEBUG ? '-MData::Dumper' : undef,
                '-Mios',
            );
            splice @result, $index, 0, @preloads;
        }

        return \@result if grep { $_ eq '-T' || $_ eq '-t' } @result;
        return \@result if !defined $ENV{PERL5LIB};

        push @result, map { "-I$_" }
                grep { length } split /\Q$Config{path_sep}\E/, $ENV{PERL5LIB};
        return \@result;
}

# runperl, run_perl - Runs a separate perl interpreter and returns its output.
# Arguments :
#   switches => [ command-line switches ]
#   nolib    => 1 # don't use -I../lib (included by default)
#   non_portable => Don't warn if a one liner contains quotes
#   prog     => one-liner (avoid quotes)
#   progs    => [ multi-liner (avoid quotes) ]
#   progfile => perl script
#   stdin    => string to feed the stdin (or undef to redirect from /dev/null)
#   stderr   => If 'devnull' suppresses stderr, if other TRUE value redirect
#               stderr to stdout
#   args     => [ command-line arguments to the perl program ]
#   verbose  => print the command line

sub exec_perl {
    my ($req) = @_;
    my $old_pwd = getcwd();
    my $pwd = $req->{pwd};
    my $runPerl = {
        switches => $req->{switches},
        nolib => $req->{nolib},
        non_portable => $req->{non_portable},
        prog => $req->{prog},
        progs => $req->{progs},
        progfile => $req->{progfile},
        stdin => $req->{stdin},
        stdin_bytes => _request_stdin_bytes_base64($req),
        stderr => $req->{stderr},
        args => $req->{args},
        verbose => $req->{verbose},
        pwd => $req->{pwd},
    };
    my $exec = _json()->utf8->canonical->pretty->encode($runPerl);
    print "\$exec: $exec\n" if $DEBUG;
    _chdir($pwd) or die "Could not chdir to $pwd: $!"
        if defined $pwd && $pwd ne '';
    my $t = eval { CBRunPerl($exec) };
    my $error = $@;
    _chdir($old_pwd) or die "Could not restore directory $old_pwd: $!";
    die $error if $error ne '';
    print "\$t: $t\n" if $DEBUG;
    return int($t);
}

sub exec_perl_capture {
    my ($req) = @_;

    # prevent NSNumber encoding
    foreach (@{$req->{args}}) {
        $_ .= "" if $_ =~ /\d*/;
    }

    my $runPerl = {
        switches => $req->{switches},
        nolib => $req->{nolib},
        non_portable => $req->{non_portable},
        prog => $req->{prog},
        progs => $req->{progs},
        progfile => $req->{progfile},
        stdin => $req->{stdin},
        stdin_bytes => _request_stdin_bytes_base64($req),
        stderr => $req->{stderr},
        args => $req->{args},
        verbose => $req->{verbose},
        pwd => $req->{pwd},
    };
    my $exec = _json()->utf8->canonical->pretty->encode($runPerl);
    print "exec_perl_capture \$exec: $exec\n" if $DEBUG;
    my ($capture_result, $error);
    local $@;
    eval {
        ($capture_result) = CBRunPerlCaptureStdout($exec);
        1;
    } or $error = $@;

    $capture_result = _normalize_capture_result($capture_result, $error);

    print "exec_perl_capture \$result: $capture_result->[1]:\n"
        if ($capture_result->[1] && $DEBUG);
    return ($capture_result);
}

sub runperl {
    die "test.pl:runperl() does not take a hashref"
        if ref $_[0] and ref $_[0] eq 'HASH';

    my %args = @_;
    if (ref $args{prog} eq 'ARRAY') {
        $args{progs} = delete $args{prog};
    }
    my $result;
    local $@;
    my $ok = eval {
        ($result) = exec_perl_capture(\%args);
        1;
    };
    if (!$ok) {
        $? = 255 << 8;
        return $@;
    }
    $? = $result->[0];
    utf8::encode($result->[1])
        if defined $result->[1] && utf8::is_utf8($result->[1]);
    return defined $result->[1] ? $result->[1] : '';
}

sub runperl_to_file {
    my ($file, $prog) = @_;
    my $result = runperl(prog => $prog);
    open my $fh, '>', $file or die "Cannot open >$file: $!";
    print $fh $result or die "Cannot write >$file: $!";
    close $fh or die "Cannot close >$file: $!";
}

sub _normalize_capture_result {
    my ($capture_result, $error) = @_;
    return $capture_result
        if ref $capture_result eq 'ARRAY' && defined $capture_result->[0];

    my $output = ref $capture_result eq 'ARRAY' ? $capture_result->[1] : undef;
    $error ||= 'CBRunPerlCaptureStdout returned no wait status';
    $error =~ s/\s+\z//;
    $output = defined $output && length $output ? "$output\n" : '';
    return [255 << 8, "${output}iOS embedded Perl failed: $error\n"];
}

sub parse_test {
    my ($pwd, $t) = @_;
    print Dumper("parse_test pwd", $pwd) if $DEBUG;
    print Dumper("parse_test t", $t) if $DEBUG;

    my @command = grep defined,
        ref $t eq 'ARRAY' ? @$t : _shell_words($t);
    shift @command while @command && $command[0] !~ /$PERL_RUNNER_NAME["']?$/;
    shift @command;

    my $file_index;
    for my $index (0 .. $#command) {
        my $candidate = $command[$index];
        my $candidate_path = $candidate =~ m{^/} ? $candidate : "$pwd/$candidate";
        if (-f $candidate_path) {
            $file_index = $index;
            last;
        }
    }

    if (! defined $file_index) {
        warn "parse_test() test file not found in command: $t\n";
        return {
            file => undef
        }
    }

    my @switches = splice @command, 0, $file_index;
    my $file = shift @command;
    my @args = @command;
    print Dumper("File", $file) if $DEBUG;
    print Dumper("Switches:", @switches) if $DEBUG;
    print Dumper("Args", @args) if $DEBUG;

    my $result = {
        progfile => $file,
        pwd => $pwd,
        switches => _perl_switches_with_environment(\@switches),
        args => \@args,
    };

    print Dumper("parse_test", $result) if $DEBUG;
    return $result
}

sub parse_cli {
    my ($pwd, $cli) = @_;
    print Dumper("parse_test pwd", $pwd) if $DEBUG;
    print Dumper("parse_test t", $cli) if $DEBUG;
    my ($file, $prog, $stderr, @args, @switches);

    $stderr = 0;
    $cli =~ s/2>&1//;

    my @cmd_words = grep { defined && $_ !~ /^\s*$/ }
        _shell_words($cli);
    my $interpreter_name = basename($^X // '');
    shift @cmd_words while @cmd_words
        && basename($cmd_words[0]) !~ /\A$PERL_RUNNER_NAME\z/
        && basename($cmd_words[0]) ne $interpreter_name;
    shift @cmd_words if @cmd_words;
    print Dumper("\@cmd_words", "@cmd_words") if $DEBUG;

    my $eval_index;
    for my $index (0 .. $#cmd_words) {
        if ($cmd_words[$index] eq '-e') {
            $eval_index = $index;
            last;
        }
    }
    if (defined $eval_index) {
        @switches = splice @cmd_words, 0, $eval_index;
        shift @cmd_words;
        $prog = shift @cmd_words;
        @args = @cmd_words;
    }

    my $file_index = -1;
    if (!defined $prog) {
        for (my $i = 0; $i < scalar @cmd_words; $i++) {
            print Dumper("trying word", $cmd_words[$i]) if $DEBUG;
            if (-f $cmd_words[$i]) {
                $file = $cmd_words[$i];
                print Dumper("File", $file) if $DEBUG;
                $file_index = $i;
                last;
            }
        }
    }

    if (!defined $prog) {
        if ($file) {
            push @args, splice @cmd_words, $file_index + 1;
            print Dumper("\@args", @args) if $DEBUG && @switches;
            @switches = splice @cmd_words, 0, $file_index;
            print Dumper("\@switches", @switches) if $DEBUG && @switches;
        } else {
            @switches = @cmd_words;
        }
    }

    @args = grep defined, @args;
    @switches = grep defined, @switches;

    my $result = {
        prog => $prog,
        progfile => $file,
        pwd => $pwd,
        switches => \@switches,
        args => \@args,
    };

    print Dumper("parse_cli", $result) if $DEBUG;
    return $result
}

sub _extract_stdin_redirection {
    my ($command) = @_;
    if ($command =~ /\A(?<prefix>.*?)\s*<\s*(?:"(?<double>[^"]*)"|'(?<single>[^']*)'|(?<bare>\S+))\s*\z/s) {
        my $file = defined $+{double} ? $+{double} : $+{single};
        $file = $+{bare} if !defined $file;
        return ($+{prefix}, $file);
    }
    return ($command, undef);
}

sub exec_test {
    my ($pwd, $test) = @_;
    die ('Could not chdir to $pwd') if ($pwd && ! _chdir($pwd));
    print "Executing: $test\nPWD: $pwd\n" if $DEBUG;
    my $json = parse_test($pwd, $test);
    print  Dumper("json", $json) if $DEBUG;
    my $result;
    local $@;

    if ($capture){
        eval {
            ($result) = exec_perl_capture($json);
        };
        $result = _normalize_capture_result($result, $@);
        print Dumper("code", $result->[0]) if $DEBUG;
        print Dumper("output", $result->[1]) if $DEBUG;
        return ($result->[0], defined $result->[1] ? $result->[1] : '');
    } else {
        eval {
            ($result) = exec_perl($json);
        };
        return ($result, "");
    }
}

sub exec_cli {
    my ($pwd, $test) = @_;
    print "Executing: $test\nPWD: $pwd\n" if $DEBUG;
    my @words = grep { defined && $_ ne '' }
        _shell_words($test);
    if (@words && basename($words[0]) eq 'cat') {
        shift @words;
        return (1, '') if !@words;
        my $output;
        eval {
            $output = join '', map { _cat_output($_) } @words;
            1;
        } or return (1, '');
        return (0, $output);
    }
    my ($command, $stdin_file) = _extract_stdin_redirection($test);
    my $stdin_path = defined $stdin_file && $stdin_file !~ m{^/}
        ? "$pwd/$stdin_file"
        : $stdin_file;
    my $json = parse_cli($pwd, $command);
    $json->{progfile} = $stdin_path if defined $stdin_path;
    print  Dumper("json", $json) if $DEBUG;
    return (-1, undef)
        if !defined $json->{prog} && !defined $json->{progfile}
        && !@{$json->{switches}};
    my $result;
    local $@;

    eval {
        ($result) = exec_perl_capture($json);
    };
    $result = _normalize_capture_result($result, $@);
    print Dumper("code", $result->[0]) if $DEBUG;
    print Dumper("output", $result->[1]) if $DEBUG;
    return ($result->[0], defined $result->[1] ? $result->[1] : '');
}

sub _make_touch_file {
    my ($file) = @_;
    sysopen my $handle, $file,
        DARWIN_O_CREAT | DARWIN_O_WRONLY, 0666
        or return 0;
    return close $handle;
}

sub _cat_output {
    my ($file) = @_;
    open(my $fh, '<:encoding(UTF-8)', $file)
        or die "Could not open file $file  $!";
    my $result;
    while (my $row = <$fh>) {
        $result .= $row;
    }
    close $fh;
    return $result;
}

sub cat {
    my $result = _cat_output(@_);
    print $result;
    return $result;
}

1;
