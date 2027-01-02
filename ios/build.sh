#!/usr/bin/env sh

############## CONFIG BEGIN ##############

# perl binaries
: "${DEBUG:=0}"
: "${DEBUG_LEAKING_SCALARS:=0}"
: "${DEBUG_LEAKING_SCALARS_FORK_DUMP:=0}"
if [ "$DEBUG" -ne 0 ]; then
  CONFIGURATION=Debug
else
  CONFIGURATION=Release
fi
export CONFIGURATION
: "${INSTALL_DIR:=local}"
if [ -n "${IOS_DEPLOYMENT_TARGET:-}" ] && [ -n "${MIN_VERSION:-}" ] &&
   [ "$IOS_DEPLOYMENT_TARGET" != "$MIN_VERSION" ]; then
  echo >&2 "IOS_DEPLOYMENT_TARGET and MIN_VERSION must match"
  exit 1
fi
: "${MIN_VERSION:=${IOS_DEPLOYMENT_TARGET:-${IPHONEOS_DEPLOYMENT_TARGET:-${TVOS_DEPLOYMENT_TARGET:-${WATCHOS_DEPLOYMENT_TARGET:-}}}}}"
export MIN_VERSION
export IOS_DEPLOYMENT_TARGET="$MIN_VERSION"
unset MACOSX_DEPLOYMENT_TARGET IPHONEOS_DEPLOYMENT_TARGET
unset TVOS_DEPLOYMENT_TARGET WATCHOS_DEPLOYMENT_TARGET
unset APPLETV_DEPLOYMENT_TARGET

# Xcode
: "${XCODE_PATH:=/Applications/Xcode.app}"
: "${XCODE_DEVELOPER_PATH:=$XCODE_PATH/Contents/Developer}"
: "${IOS_DEVICE_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk}"
: "${IOS_SIMULATOR_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk}"
: "${APPLETV_DEVICE_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/AppleTVOS.platform/Developer/SDKs/AppleTVOS.sdk}"
: "${APPLETV_SIMULATOR_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/AppleTVSimulator.platform/Developer/SDKs/AppleTVSimulator.sdk}"
: "${WATCHOS_DEVICE_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/WatchOS.platform/Developer/SDKs/WatchOS.sdk}"
: "${WATCHOS_SIMULATOR_SDK_PATH:=$XCODE_PATH/Contents/Developer/Platforms/WatchSimulator.platform/Developer/SDKs/WatchSimulator.sdk}"

############## CONFIG END ##############

SCRIPTPATH="$( cd "$(dirname "$0")" >/dev/null 2>&1 ; pwd -P )"

PERL_REVISION=5

PERL_MAJOR_VERSION=`awk '/define[ 	]+PERL_VERSION/ {print $3}' "$SCRIPTPATH/../patchlevel.h"`
PERL_MINOR_VERSION=`awk '/define[ 	]+PERL_SUBVERSION/ {print $3}' "$SCRIPTPATH/../patchlevel.h"`

if [ -z "${IOS_TARGET:-}" ]; then
  echo >&2 "IOS_TARGET must name the target SDK"
  exit 1
fi

if [ -z "${MIN_VERSION:-}" ]; then
  sdk_path=$(xcrun --sdk "$IOS_TARGET" --show-sdk-path) ||
    { echo >&2 "Unable to locate the $IOS_TARGET SDK with xcrun"; exit 1; }
  MIN_VERSION=$(/usr/libexec/PlistBuddy \
    -c "Print :SupportedTargets:$IOS_TARGET:MinimumDeploymentTarget" \
    "$sdk_path/SDKSettings.plist") ||
    { echo >&2 "Unable to read the default deployment target from $sdk_path"; exit 1; }
fi
export MIN_VERSION
export IOS_DEPLOYMENT_TARGET="$MIN_VERSION"

case "$IOS_TARGET" in
  iphoneos|appletvos|watchos)
    SIMULATOR_BUILD=0
    ;;
  iphonesimulator|appletvsimulator|watchsimulator)
    SIMULATOR_BUILD=1
    ;;
  *)
    echo >&2 "Unsupported target SDK: $IOS_TARGET"
    echo >&2 "Use iphoneos, iphonesimulator, appletvos, appletvsimulator, watchos, or watchsimulator"
    exit 1
    ;;
esac

case "$IOS_TARGET" in
  iphoneos|iphonesimulator) target_appletv=0; target_applewatch=0 ;;
  appletvos|appletvsimulator) target_appletv=1; target_applewatch=0 ;;
  watchos|watchsimulator) target_appletv=0; target_applewatch=1 ;;
esac
if { [ -n "${PERL_APPLETV:-}" ] && [ "$PERL_APPLETV" != "$target_appletv" ]; } ||
   { [ -n "${PERL_APPLEWATCH:-}" ] && [ "$PERL_APPLEWATCH" != "$target_applewatch" ]; }; then
  echo >&2 "Ignoring PERL_APPLETV/PERL_APPLEWATCH values that conflict with IOS_TARGET=$IOS_TARGET"
fi
PERL_APPLETV=$target_appletv
PERL_APPLEWATCH=$target_applewatch
export PERL_APPLETV PERL_APPLEWATCH

if [ $PERL_APPLETV -ne 0 ]; then
  PLATFORM_TAG="appletv"
  DEVICE_SDK_PATH="$APPLETV_DEVICE_SDK_PATH"
  SIMULATOR_SDK_PATH="$APPLETV_SIMULATOR_SDK_PATH"
  PERL_PLATFORM_TAG="PERL_APPLETV"
  export PERL_IOS=1
elif [ $PERL_APPLEWATCH -ne 0 ]; then
  PLATFORM_TAG="watch"
  DEVICE_SDK_PATH="$WATCHOS_DEVICE_SDK_PATH"
  SIMULATOR_SDK_PATH="$WATCHOS_SIMULATOR_SDK_PATH"
  PERL_PLATFORM_TAG="PERL_APPLEWATCH"
  export PERL_IOS=1
else
  PLATFORM_TAG="iphone"
  DEVICE_SDK_PATH="$IOS_DEVICE_SDK_PATH"
  SIMULATOR_SDK_PATH="$IOS_SIMULATOR_SDK_PATH"
  PERL_PLATFORM_TAG="PERL_IOS"
  export PERL_IOS=1
fi

WORKDIR=`pwd`
PREFIX="$WORKDIR/$INSTALL_DIR"
PERL_VERSION="$PERL_REVISION.$PERL_MAJOR_VERSION.$PERL_MINOR_VERSION"
: "${PERL_BUILD_DIR:=$WORKDIR/perl-$PERL_VERSION}"
export PERL_BUILD_DIR

# Keep direct build.sh invocations equivalent to the test.sh driver for the
# framework and iOS XS source paths.
: "${IOS_FRAMEWORK_DIR:=$PERL_BUILD_DIR/ios/ios}"
: "${IOS_MODULE_PATH:=$IOS_FRAMEWORK_DIR}"
: "${IOS_CPAN_DIR:=$IOS_MODULE_PATH/CPAN}"
: "${IOS_CPAN_EXT_DIR:=$PERL_BUILD_DIR/ext/ios}"
export IOS_FRAMEWORK_DIR IOS_MODULE_PATH IOS_CPAN_DIR IOS_CPAN_EXT_DIR

# Cross-test files must not be shared between builds. Configure expands this
# path into Cross/to-cp, so each run gets an isolated staging tree.
CROSS_TARGET_DIR=`mktemp -d "${TMPDIR:-/tmp}/perl-ios-cross.XXXXXX"` || exit 1
trap 'rm -Rf "$CROSS_TARGET_DIR"' EXIT

if [ "$SIMULATOR_BUILD" -eq 1 ]; then
  HOST_ARCH=$(uname -m)
  case "$HOST_ARCH" in
    arm64|x86_64) ;;
    *)
      echo >&2 "Unsupported macOS host architecture for simulator build: $HOST_ARCH"
      exit 1
      ;;
  esac
  if [ -n "${PERL_ARCH:-}" ] && [ "$PERL_ARCH" != "$HOST_ARCH" ]; then
    echo >&2 "Simulator builds require host architecture $HOST_ARCH; PERL_ARCH=$PERL_ARCH was requested"
    exit 1
  fi
  if [ -n "${ARCHS:-}" ] && [ "$ARCHS" != "$HOST_ARCH" ]; then
    echo >&2 "Simulator builds require host architecture $HOST_ARCH; ARCHS=$ARCHS was requested"
    exit 1
  fi
  PERL_ARCH="$HOST_ARCH"
  ARCHS="$HOST_ARCH"
  export ARCHS
  echo "Using host architecture $PERL_ARCH for simulator build"
else
  : "${PERL_ARCH:=${ARCHS:-arm64}}"
  ARCHS="$PERL_ARCH"
  export ARCHS
fi

# Platform version flags select the correct Mach-O platform for all link steps.
case "$IOS_TARGET" in
  iphonesimulator)
    MIN_VERSION_TAG="-mios-simulator-version-min=$MIN_VERSION"
    ;;
  appletvsimulator)
    MIN_VERSION_TAG="-mtvos-simulator-version-min=$MIN_VERSION"
    ;;
  watchsimulator)
    MIN_VERSION_TAG="-mwatchos-simulator-version-min=$MIN_VERSION"
    ;;
  *)
    MIN_VERSION_TAG="-m${PLATFORM_TAG}os-version-min=$MIN_VERSION"
    ;;
esac

case "$PERL_ARCH" in
  arm64|armv7|armv7s|armv7k|x86_64|i386) ;;
  *)
    echo >&2 "Unsupported architecture: $PERL_ARCH"
    exit 1
    ;;
esac

mkdir "$PREFIX"
mkdir "$PREFIX/lib"
mkdir "$PREFIX/include"

# Passed to Configure as optimize; Release keeps optimization and emits DWARF.
if [ $DEBUG -eq 1 ]; then
  OPTIMIZER="-O0 -g"
else
  OPTIMIZER="-O3 -g"
fi

if [ $SIMULATOR_BUILD -eq 0 ] && [ $PERL_APPLEWATCH -ne 0 ]; then
  PERL_ARCH="armv7k"
fi

ARCH_FLAGS="-arch $PERL_ARCH"

SIMULATOR_BUILD_FLAGS="-DPERL_IOS -I$PREFIX/include -I$PERL_BUILD_DIR -I$SIMULATOR_SDK_PATH/usr/include $ARCH_FLAGS $MIN_VERSION_TAG -isysroot $SIMULATOR_SDK_PATH"
# Apple silicon only runs signed simulator executables, and ld does not sign every target.
SIMULATOR_LINK_FLAGS="-DPERL_IOS $ARCH_FLAGS $MIN_VERSION_TAG -isysroot $SIMULATOR_SDK_PATH -L$PREFIX/lib -L$SIMULATOR_SDK_PATH/usr/lib -Wl,-adhoc_codesign"

DEVICE_BUILD_FLAGS="-DPERL_IOS -I$PREFIX/include -I$PERL_BUILD_DIR -I$DEVICE_SDK_PATH/usr/include $ARCH_FLAGS $MIN_VERSION_TAG -isysroot $DEVICE_SDK_PATH"
DEVICE_LINK_FLAGS="-DPERL_IOS $ARCH_FLAGS $MIN_VERSION_TAG -isysroot $DEVICE_SDK_PATH -L$PREFIX/include -L$DEVICE_SDK_PATH/usr/lib"

if [ $SIMULATOR_BUILD -ne 0 ]; then
  BUILD_FLAGS="$SIMULATOR_BUILD_FLAGS"
  BUILD_FLAGS="$BUILD_FLAGS -DNO_LOCALE"
  LINK_FLAGS="$SIMULATOR_LINK_FLAGS"
  SDK_PATH="$SIMULATOR_SDK_PATH"
else
  BUILD_FLAGS="$DEVICE_BUILD_FLAGS"
  LINK_FLAGS="$DEVICE_LINK_FLAGS"
  SDK_PATH="$DEVICE_SDK_PATH"
fi

# DEBUG_LEAKING_SCALARS changes the SV layout and must be enabled for the
# complete Perl, XS, and framework build. Keep it opt-in for normal builds.
if [ "$DEBUG_LEAKING_SCALARS" -ne 0 ] ||
   [ "$DEBUG_LEAKING_SCALARS_FORK_DUMP" -ne 0 ]; then
  BUILD_FLAGS="$BUILD_FLAGS -DDEBUG_LEAKING_SCALARS"
fi
if [ "$DEBUG_LEAKING_SCALARS_FORK_DUMP" -ne 0 ]; then
  BUILD_FLAGS="$BUILD_FLAGS -DDEBUG_LEAKING_SCALARS_FORK_DUMP"
fi

if [ -n "${IOS_PLATFORM:-}" ] && [ "$IOS_PLATFORM" != "$IOS_TARGET" ]; then
  echo >&2 "Ignoring IOS_PLATFORM=$IOS_PLATFORM; IOS_TARGET=$IOS_TARGET selects the SDK"
fi
IOS_PLATFORM="$IOS_TARGET"
export IOS_PLATFORM
export IOS_ARCH="$PERL_ARCH"
export IOS_SDKROOT="$SDK_PATH"

BUILD_FLAGS="$BUILD_FLAGS -D$PERL_PLATFORM_TAG"
LINK_FLAGS="$LINK_FLAGS -D$PERL_PLATFORM_TAG"

######################################################
# Build perl
######################################################

boot_simulator_for_probes() {
  local simulator_uuid="${IOS_DEVICE_UUID:-}"

  case "$IOS_PLATFORM" in
    *simulator) ;;
    *) return 0 ;;
  esac
  if [ -z "$simulator_uuid" ]; then
    echo >&2 "IOS_DEVICE_UUID is unset. Set it to the selected simulator UUID and try again"
    return 1
  fi

  echo "Ensuring simulator $simulator_uuid is booted for Configure probes"
  xcrun simctl boot "$simulator_uuid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$simulator_uuid" -b
}

build_perl() {
  cd "$WORKDIR"

  if [ -d "$WORKDIR/ext" ]; then
    for archive in "$WORKDIR"/ext/*
    do
      case "$archive" in
        *.tar.gz|*.tar.bz2|*.tar.xz|*.tgz|*.zip)
          echo >&2 "Archive inputs are not supported; expand $archive under $WORKDIR/ext first"
          return 1
          ;;
      esac
    done
    # Expanded extension sources are the only build input. They are copied
    # into the generated tree before Configure and compilation.
    mkdir -p "$PERL_BUILD_DIR/ext"
    rsync -a "$WORKDIR/ext/" "$PERL_BUILD_DIR/ext/"
  fi

  cd "$PERL_BUILD_DIR"

  export SDKROOT="$SDK_PATH"
  export CC=/usr/bin/clang

  # export min version
  if [ $PERL_APPLETV -ne 0 ]; then
    export APPLETV_DEPLOYMENT_TARGET="$MIN_VERSION"
  elif [ $PERL_APPLEWATCH -ne 0 ]; then
    export WATCHOS_DEPLOYMENT_TARGET="$MIN_VERSION"
  else
    export IPHONEOS_DEPLOYMENT_TARGET="$MIN_VERSION"
  fi

  boot_simulator_for_probes || exit 1

  env -u SDKROOT \
    -u IPHONEOS_DEPLOYMENT_TARGET \
    -u APPLETV_DEPLOYMENT_TARGET \
    -u WATCHOS_DEPLOYMENT_TARGET \
    ./Configure -des -Dusedevel \
    -Dusecrosscompile \
    -U i_gdbmndbm \
    -U i_gdbm_ndbm \
    -Duseshrplib \
    -Dusethreads \
    -Dd_pseudofork=define \
    -Dtargethost=physical-device \
    -Dtargetrun=darwin-ios \
    -Dtargetarch="${PERL_ARCH}-darwin" \
    -Dtargetdir="$CROSS_TARGET_DIR" \
    -Dcc=/usr/bin/clang \
    -Dccflags="$BUILD_FLAGS" \
    -Doptimize="$OPTIMIZER" \
    -Dldflags="$LINK_FLAGS" \
    -Dlibs='-lm -lc' \
    -Dprefix="$PREFIX"

  # The core make invokes make_ext.pl for ext/ios. Stage the iOS module
  # sources before that invocation so ios.pm is available in the build tree.
  mkdir -p "$IOS_CPAN_EXT_DIR"
  chmod -R +w "$IOS_CPAN_EXT_DIR"
  echo cp -Rv "$IOS_CPAN_DIR/." "$IOS_CPAN_EXT_DIR/"
  cp -Rv "$IOS_CPAN_DIR/." "$IOS_CPAN_EXT_DIR/"

  make depend
  check_exit_code

  make
  check_exit_code

  prepare_ios_module_source
  build_ios_framework

  DYLD_LIBRARY_PATH=`pwd` ./miniperl -Ilib make_ext.pl ext/ios/pm_to_blib  MAKE="$XCODE_DEVELOPER_PATH/usr/bin/make" LIBPERL_A=libperl.dylib
  check_exit_code

  make test_prep
  check_exit_code
  #make test would fail

  make install
  check_exit_code

  # Generate symbols for both optimized and debug builds.
  echo "Generate libperl.dylib.dSYM..."
  pushd "$PREFIX/lib/perl5/$PERL_VERSION/darwin-thread-multi-2level/CORE"
  dsymutil libperl.dylib
  check_exit_code
  echo "$PREFIX/lib/perl5/$PERL_VERSION/darwin-thread-multi-2level/CORE/libperl.dylib.dSYM"
  popd

  #change install name of library for embedding
  chmod +w "$PREFIX/lib/perl5/$PERL_VERSION/darwin-thread-multi-2level/CORE/libperl.dylib"
  install_name_tool -id @rpath/libperl.dylib "$PREFIX/lib/perl5/$PERL_VERSION/darwin-thread-multi-2level/CORE/libperl.dylib"
  cd ..
}

delete_installed_perl() {
  rm -Rf "$PREFIX/bin"/*
  rm -Rf "$PREFIX/lib"/*
  rm -Rf "$PREFIX/doc"/*
  rm -Rf "$PREFIX/share"/*
  rm -Rf "$PREFIX/include"/*
}

check_exit_code() {
  status=${1:-$?}
  if [ "$status" -ne 0 ]; then
    echo "Failed to build perl for Apple platform $PLATFORM_TAG"
    exit "$status"
  fi
}

build_ios_framework() {
    local framework_other_cflags=""
    if [ "$SIMULATOR_BUILD" -ne 0 ]; then
      framework_other_cflags="-DNO_LOCALE"
    fi
    make -C "$SCRIPTPATH" framework \
      IOS_TARGET="$IOS_TARGET" \
      CONFIGURATION="$CONFIGURATION" \
      PERL_BUILD_DIR="$PERL_BUILD_DIR" \
      ARCHS="$ARCHS" \
      MIN_VERSION="$MIN_VERSION" \
      FRAMEWORK_OTHER_CFLAGS="$framework_other_cflags"
    check_exit_code
}

prepare_ios_module_source() {
    mkdir -p "$PERL_BUILD_DIR/ext/ios"
    # The host miniperl built by Configure; no external host Perl is needed.
    (cd "$PERL_BUILD_DIR" && ./miniperl -Ilib -MExtUtils::ParseXS -e \
      'ExtUtils::ParseXS::process_file(filename => $ARGV[0], output => $ARGV[1])' \
      "$IOS_FRAMEWORK_DIR/CPAN/ios.xs" "$PERL_BUILD_DIR/ext/ios/ios.m")
    check_exit_code
}

delete_installed_perl
build_perl
