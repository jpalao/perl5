# Native signal probe

This probe isolates native `pthread_kill()` behavior from Perl's logical-PID
and interpreter-routing code. It creates three threads:

- the process main thread;
- a worker thread;
- a child thread created by the worker.

Each source thread signals every target thread, including itself. The expected
output contains nine cases, each with `result=0`, `errno=0`, and
`handler_delta=1`.

## Run on macOS

From the Perl repository root:

```sh
cd /path/to/perl5
clang -Wall -Wextra -Werror -pthread \
  ios/test/native-signal-probe/native-signal-probe.c \
  -o /tmp/native-signal-probe
/tmp/native-signal-probe
rm -f /tmp/native-signal-probe
```

The command exits zero only when all nine cases pass. The current successful
output is:

```text
probe=main->main result=0 errno=0 handler_delta=1
probe=main->worker result=0 errno=0 handler_delta=1
probe=main->child result=0 errno=0 handler_delta=1
probe=worker->main result=0 errno=0 handler_delta=1
probe=worker->worker result=0 errno=0 handler_delta=1
probe=worker->child result=0 errno=0 handler_delta=1
probe=child->main result=0 errno=0 handler_delta=1
probe=child->worker result=0 errno=0 handler_delta=1
probe=child->child result=0 errno=0 handler_delta=1
```

`pthread_kill()` returns an error number directly; it does not promise to set
`errno`. Therefore, the probe prints both values. A nonzero `result` or a
`handler_delta` other than one identifies a failed case.

## Run in an iOS simulator

The simulator run requires an app bundle because `simctl` launches an
executable through an installed application. Set `SIMULATOR_UDID` to an
available iPhone simulator:

```sh
xcrun simctl list devices available
export SIMULATOR_UDID=<simulator-udid>
```

Build the probe for the installed simulator SDK and create a minimal app
bundle:

```sh
cd /path/to/perl5
set -eu

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/native-signal-probe.XXXXXX")"
SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)"
clang -arch arm64 \
  -isysroot "$SDKROOT" \
  -mios-simulator-version-min=15.0 \
  -Wall -Wextra -Werror -pthread \
  ios/test/native-signal-probe/native-signal-probe.c \
  -o "$BUILD_DIR/NativeSignalProbe"

APP="$BUILD_DIR/NativeSignalProbe.app"
mkdir "$APP"
cp "$BUILD_DIR/NativeSignalProbe" "$APP/NativeSignalProbe"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>NativeSignalProbe</string>
  <key>CFBundleIdentifier</key>
  <string>com.example.NativeSignalProbe</string>
  <key>CFBundleName</key>
  <string>NativeSignalProbe</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>MinimumOSVersion</key>
  <string>15.0</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
xcrun simctl install "$SIMULATOR_UDID" "$APP"
xcrun simctl launch "$SIMULATOR_UDID" com.example.NativeSignalProbe
```

The nine probe lines are printed by `simctl launch`. The temporary directory
is retained for inspection; remove the exact directory shown by the command
after collecting any logs:

```sh
rm -rf "$BUILD_DIR"
```

If the simulator architecture differs from `arm64`, use the architecture
reported by `uname -m` or build a matching simulator architecture explicitly.
Use the simulator deployment target supported by the installed SDK and the
test environment; `15.0` above matches the current port baseline.

## Physical-device run

A physical iPhoneOS build uses `xcrun --sdk iphoneos` instead of
`iphonesimulator` and requires a valid development signing identity and
 provisioning profile. Do not use the simulator's ad-hoc signature. First
confirm the signing setup:

```sh
xcodebuild -version
security find-identity -v -p codesigning
xcrun devicectl list devices
```

After signing the resulting `NativeSignalProbe.app` with the selected
development team, install and launch it with the device CLI appropriate to the
installed Xcode version. Record the device model, iOS version, SDK, signing
identity, and complete nine-line output alongside the run. A simulator result
does not substitute for physical-device validation.

The complete matrix has been validated on the iPad mini 3 running iOS 12.5.8
using `ios-deploy 1.11.4`, Xcode 15.2 DeviceSupport symbols, and interactive
LLDB. When LLDB stops on the first intentional `SIGUSR1`, run:

```lldb
process handle SIGUSR1 -s false -n false -p true
continue
```

The probe then printed all nine successful cases and exited with status zero.

## Interactive LLDB on the iOS 12 device

For the iPad mini 3 running iOS 12.5.8, the proven interactive launcher is
`ios-deploy`, not `idevicedebug`:

```sh
ios-deploy \
  --noinstall \
  --debug \
  --bundle "$APP"
```

Wait for the `(lldb)` prompt and the standalone `success` line. Before
continuing after the first stop, configure LLDB not to intercept the signal
being tested:

```lldb
process handle SIGUSR1 -s false -n false -p true
breakpoint set --name run_signal_case
process interrupt
continue
```

Without the `process handle` command, LLDB stops at
`libsystem_kernel.dylib::__pthread_kill` with `stop reason = signal SIGUSR1`.
That is expected delivery of the test signal, not a probe crash. Do not issue
`quit` while the process is still being continued; LLDB warns that quitting
will kill the inferior process.

