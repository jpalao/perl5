use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3;
use Test::More;
use Symbol qw(gensym);

plan skip_all => 'requires a Unix shell' if $^O eq 'MSWin32';

my $source = File::Spec->rel2abs(File::Spec->catdir($Bin, '..', '..', '..'));
my $script = File::Spec->catfile($source, 'ios', 'test.sh');
open my $patchlevel, '<', File::Spec->catfile($source, 'patchlevel.h')
    or die "patchlevel.h: $!";
my ($perl_major, $perl_minor);
while (my $line = <$patchlevel>) {
    $perl_major = $1 if $line =~ /^#define\s+PERL_VERSION\s+(\d+)/;
    $perl_minor = $1 if $line =~ /^#define\s+PERL_SUBVERSION\s+(\d+)/;
}
close $patchlevel or die "patchlevel.h: $!";
die "Could not determine Perl version from patchlevel.h\n"
    unless defined $perl_major && defined $perl_minor;
my $perl_version = "5.$perl_major.$perl_minor";
my $temp = tempdir('perl-ios-workflow-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
my $tools = File::Spec->catdir($temp, 'tools');
my $container = File::Spec->catdir($temp, 'container');
my $build = File::Spec->catdir($temp, 'build');
make_path($tools, "$build/.git", "$container/Documents");

sub write_executable {
    my ($path, $contents) = @_;
    open my $file, '>', $path or die "$path: $!";
    print {$file} $contents;
    close $file or die "$path: $!";
    chmod 0755, $path or die "chmod $path: $!";
}

write_executable(
    File::Spec->catfile($tools, 'xcrun'),
    <<'XCRUN',
#!/bin/sh
case "$*" in
    *"simctl get_app_container"*)
        printf '%s\n' "$MOCK_CONTAINER"
        ;;
    *"simctl launch"*)
        mkdir -p "$MOCK_CONTAINER/Documents/perl-$MOCK_PERL_VERSION/build"
        printf '0\n' > "$MOCK_CONTAINER/Documents/perl-$MOCK_PERL_VERSION/build/perl-tests.status"
        ;;
    *"devicectl --version"*)
        exit 1
        ;;
    *)
        exit 0
        ;;
esac
XCRUN
);

write_executable(
    File::Spec->catfile($tools, 'rsync'),
    <<'RSYNC',
#!/bin/sh
source=
destination=
for argument
do
    case "$argument" in
        -*)
            ;;
        *)
            source="$destination"
            destination="$argument"
            ;;
    esac
done
mkdir -p "$destination"
cp -R "$source/." "$destination/"
RSYNC
);

write_executable(
    File::Spec->catfile($tools, 'ios-deploy'),
    <<'IOS_DEPLOY',
#!/bin/sh
case "$*" in
    *" --upload "*)
        printf 'uploaded\n' > "$MOCK_UPLOAD_MARKER"
        ;;
esac
IOS_DEPLOY
);

sub run_phase {
    my ($phase, %extra) = @_;
    my $stderr = gensym;
    local %ENV = (
        PATH => join(':', $tools, '/usr/bin', '/bin', '/usr/sbin', '/sbin'),
        HOME => $temp,
        MACOS_PERL_PATH => $^X,
        PERL_IOS_WORKDIR => $temp,
        PERL5_SOURCE_ROOT => $source,
        PERL_BUILD_DIR => $build,
        PERL_VERSION => $perl_version,
        MOCK_PERL_VERSION => $perl_version,
        INSTALL_DIR => 'install',
        PRODUCT_BUNDLE_IDENTIFIER => 'net.example.workflow',
        RUNNER_NAME => 'GitHub Actions 1000001666',
        IOS_DEVICE_UUID => 'fixture-device',
        IOS_TARGET => 'iphonesimulator',
        IPHONEOS_DEPLOYMENT_TARGET => '12.0',
        IOS_TEST_APP => 'iphone-runner',
        TEST_LOG_WAIT_TIMEOUT => 2,
        MOCK_CONTAINER => $container,
        %extra,
    );
    my $pid = open3(my $in, my $out, $stderr, '/bin/bash', $script, $phase);
    close $in;
    local $/;
    my $stdout = <$out> // '';
    my $errors = <$stderr> // '';
    waitpid($pid, 0);
    return ($? >> 8, $stdout, $errors);
}

my ($status, $stdout, $stderr) = run_phase('copy');
is($status, 0, 'simulator copy phase succeeds independently');
is($stderr, '', 'simulator copy phase has no shell error');

($status, $stdout, $stderr) = run_phase('launch');
is($status, 0, 'simulator launch phase resolves its own data container');
is($stderr, '', 'simulator launch phase has no shell error');

my $upload_marker = File::Spec->catfile($temp, 'upload-marker');
($status, $stdout, $stderr) = run_phase(
    'copy',
    IOS_TARGET => 'iphoneos',
    DEVICE_TRANSPORT => 'ios-deploy',
    MOCK_UPLOAD_MARKER => $upload_marker,
);
is($status, 0, 'physical-device copy phase uses device transport independently');
ok(-f $upload_marker, 'physical-device copy reaches ios-deploy upload');

done_testing;
