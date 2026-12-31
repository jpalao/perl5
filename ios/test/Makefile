SHELL := /bin/sh

ifeq ($(strip $(IOS_TARGET)),)
$(error IOS_TARGET is required; use iphoneos, iphonesimulator, appletvos, appletvsimulator, watchos, or watchsimulator)
endif
HARNESS_APP ?= iphone-runner
CONFIGURATION ?= Release
PERL_BUILD_DIR ?= $(abspath $(CURDIR)/../../local)
PERL_INSTALL_PREFIX ?= $(PERL_BUILD_DIR)/local
PERL_DIST_PATH ?= $(PERL_INSTALL_PREFIX)/lib/perl5
PERL_VERSION ?= 5.$(shell awk '/define[ 	]+PERL_VERSION/ {print $$3}' $(CURDIR)/../../patchlevel.h).$(shell awk '/define[ 	]+PERL_SUBVERSION/ {print $$3}' $(CURDIR)/../../patchlevel.h)
SIMULATOR_TARGETS := iphonesimulator appletvsimulator watchsimulator
ARCHS ?= $(if $(filter $(IOS_TARGET),$(SIMULATOR_TARGETS)),$(shell uname -m),$(if $(filter watchos,$(IOS_TARGET)),armv7k,arm64))
MIN_VERSION ?= $(shell sdk_path=$$(xcrun --sdk "$(IOS_TARGET)" --show-sdk-path) && /usr/libexec/PlistBuddy -c 'Print :SupportedTargets:$(IOS_TARGET):MinimumDeploymentTarget' "$$sdk_path/SDKSettings.plist")
IOS_FRAMEWORK_PATH ?= $(PERL_BUILD_DIR)/ios/Build/Products/$(CONFIGURATION)-$(IOS_TARGET)
INSTALL_ROOT ?= $(CURDIR)/Build/Install
MACOS_PERL_PATH ?= $(shell command -v perl)
IOS_SOURCE_DIR := $(CURDIR)
PERL_APP ?= $(HARNESS_APP)
RUNNER_BUNDLE_IDENTIFIER ?= $(if $(filter appletv-runner,$(HARNESS_APP)),net.pytm.perl.appletv,net.pytm.perl.foundation-runner)
RUNNER_SOURCE := $(IOS_SOURCE_DIR)/iphone-runner/main.m
RUNNER_INFO_PLIST := $(IOS_SOURCE_DIR)/$(HARNESS_APP)/Info.plist
RUNNER_OBJECT_DIR := $(CURDIR)/Build/Objects/$(CONFIGURATION)-$(IOS_TARGET)/$(PERL_APP)
RUNNER_OBJECT := $(RUNNER_OBJECT_DIR)/main.o
RUNNER_APP := $(INSTALL_ROOT)/Applications/$(PERL_APP).app
RUNNER_EXECUTABLE := $(RUNNER_APP)/$(PERL_APP)
CODE_SIGN_IDENTITY ?= -
PROVISIONING_PROFILE_PATH ?=
WATCH_SDKROOT ?= $(shell xcrun --sdk "$(IOS_TARGET)" --show-sdk-path)
WATCH_TARGET_TRIPLE := $(if $(filter watchsimulator,$(IOS_TARGET)),$(ARCHS)-apple-watchos$(MIN_VERSION)-simulator,$(ARCHS)-apple-watchos$(MIN_VERSION))
WATCH_OBJECT_DIR := $(CURDIR)/Build/Objects/$(CONFIGURATION)-$(IOS_TARGET)/watch-runner
WATCH_OBJC_OBJECT := $(WATCH_OBJECT_DIR)/WatchRunner.o
WATCH_SWIFT_OBJECT := $(WATCH_OBJECT_DIR)/WatchRunnerApp.o
WATCH_HOST_OBJECT := $(WATCH_OBJECT_DIR)/watch-main.o
WATCH_APP := $(INSTALL_ROOT)/Applications/watch-runner.app
WATCH_HOST_EXECUTABLE := $(WATCH_APP)/watch-runner
WATCH_EXTENSION := $(WATCH_APP)/PlugIns/watch-runner-extension.appex
WATCH_EXTENSION_EXECUTABLE := $(WATCH_EXTENSION)/watch-runner-extension
IOS_FRAMEWORK_HEADERS_PATH := $(IOS_FRAMEWORK_PATH)/ios.framework/Headers
PERL_CORE_PATH ?= $(PERL_DIST_PATH)/$(PERL_VERSION)/darwin-thread-multi-2level/CORE
PERL_CORE_HEADERS_PATH := $(PERL_CORE_PATH)
SDKROOT ?= $(shell xcrun --sdk "$(IOS_TARGET)" --show-sdk-path)
ifeq ($(origin CC),default)
CC := $(shell xcrun --sdk "$(IOS_TARGET)" --find clang)
endif
ifeq ($(filter $(IOS_TARGET),appletvos appletvsimulator),)
ifeq ($(filter $(IOS_TARGET),watchos watchsimulator),)
FOUNDATION_RUNNER_MIN_FLAG := -m$(if $(filter iphonesimulator,$(IOS_TARGET)),ios-simulator,ios)-version-min=$(MIN_VERSION)
else
FOUNDATION_RUNNER_MIN_FLAG := -m$(if $(filter watchsimulator,$(IOS_TARGET)),watchos-simulator,watchos)-version-min=$(MIN_VERSION)
endif
else
FOUNDATION_RUNNER_MIN_FLAG := -m$(if $(filter appletvsimulator,$(IOS_TARGET)),tvos-simulator,tvos)-version-min=$(MIN_VERSION)
endif
FOUNDATION_RUNNER_FLAGS := -arch $(ARCHS) -isysroot "$(SDKROOT)" \
	$(FOUNDATION_RUNNER_MIN_FLAG) -fobjc-abi-version=2 \
	-fobjc-legacy-dispatch -fobjc-weak -fno-common \
	-DPERL_RUNTIME_VERSION=\"$(PERL_VERSION)\" \
	-I"$(PERL_BUILD_DIR)" -I"$(PERL_CORE_HEADERS_PATH)" \
	-I"$(IOS_FRAMEWORK_HEADERS_PATH)" -F"$(IOS_FRAMEWORK_PATH)"
FOUNDATION_RUNNER_LDFLAGS := $(FOUNDATION_RUNNER_FLAGS) \
	-F"$(IOS_FRAMEWORK_PATH)" -Wl,-rpath,@executable_path/Frameworks \
	-framework UIKit -framework Foundation -framework ios
WATCH_CFLAGS := -arch $(ARCHS) -isysroot "$(WATCH_SDKROOT)" \
	$(if $(filter watchsimulator,$(IOS_TARGET)),-mwatchos-simulator-version-min=$(MIN_VERSION),-mwatchos-version-min=$(MIN_VERSION)) \
	-DPERL_RUNTIME_VERSION=\"$(PERL_VERSION)\" \
	-fobjc-arc -I"$(PERL_BUILD_DIR)" -I"$(PERL_CORE_HEADERS_PATH)" \
	-I"$(IOS_FRAMEWORK_HEADERS_PATH)" -F"$(IOS_FRAMEWORK_PATH)"
WATCH_SWIFT_FLAGS := -target "$(WATCH_TARGET_TRIPLE)" -sdk "$(WATCH_SDKROOT)" \
	-parse-as-library \
	-import-objc-header "$(IOS_SOURCE_DIR)/watch-runner/WatchRunner-Bridging-Header.h" \
	-I"$(IOS_FRAMEWORK_HEADERS_PATH)" -F"$(IOS_FRAMEWORK_PATH)"
WATCH_LINK_FLAGS := -target "$(WATCH_TARGET_TRIPLE)" -sdk "$(WATCH_SDKROOT)" \
	-F"$(IOS_FRAMEWORK_PATH)" -Xlinker -rpath -Xlinker @executable_path/Frameworks \
	-framework ios -framework SwiftUI -framework WatchKit

ifeq ($(filter $(IOS_TARGET),appletvos appletvsimulator),)
ifeq ($(filter $(IOS_TARGET),watchos watchsimulator),)
PLATFORM_DEPLOYMENT_SETTING := IPHONEOS_DEPLOYMENT_TARGET=$(MIN_VERSION)
else
PLATFORM_DEPLOYMENT_SETTING := WATCHOS_DEPLOYMENT_TARGET=$(MIN_VERSION)
endif
else
PLATFORM_DEPLOYMENT_SETTING := TVOS_DEPLOYMENT_TARGET=$(MIN_VERSION)
endif

PERL_CORE_PATH := $(PERL_DIST_PATH)/$(PERL_VERSION)/darwin-thread-multi-2level/CORE
FRAMEWORK_HEADERS_PATH := $(IOS_FRAMEWORK_PATH)/ios.framework/Headers

.PHONY: all install direct-runner-install watch-runner-install clean

all: install

ifeq ($(HARNESS_APP),watch-runner)
install: watch-runner-install
else ifneq ($(filter $(HARNESS_APP),iphone-runner appletv-runner),)
install: direct-runner-install
else
$(error Unsupported HARNESS_APP '$(HARNESS_APP)')
endif

direct-runner-install: $(RUNNER_EXECUTABLE)
	@mkdir -p "$(dir $(RUNNER_APP))"
	@if [ "$(IOS_TARGET)" = iphoneos ] || [ "$(IOS_TARGET)" = appletvos ] || [ "$(IOS_TARGET)" = watchos ]; then \
		test -n "$(CODE_SIGN_IDENTITY)" && test "$(CODE_SIGN_IDENTITY)" != - || { echo "A real signing identity is required for $(IOS_TARGET)" >&2; exit 2; }; \
		test -f "$(PROVISIONING_PROFILE_PATH)" || { echo "A provisioning profile is required for $(IOS_TARGET)" >&2; exit 2; }; \
	fi
	@cp "$(RUNNER_INFO_PLIST)" "$(RUNNER_APP)/Info.plist"
	@sed -i '' \
		-e 's/\$$(EXECUTABLE_NAME)/$(PERL_APP)/g' \
		-e 's/\$$(PRODUCT_BUNDLE_IDENTIFIER)/$(RUNNER_BUNDLE_IDENTIFIER)/g' \
		-e 's/\$$(PRODUCT_NAME)/$(PERL_APP)/g' \
		"$(RUNNER_APP)/Info.plist"
	@TARGET_BUILD_DIR="$(INSTALL_ROOT)/Applications" \
		WRAPPER_NAME="$(PERL_APP).app" \
		PRODUCT_NAME="$(PERL_APP)" \
		TARGET_NAME="$(PERL_APP)" \
		PROJECT_DIR="$(CURDIR)" \
		EXPANDED_CODE_SIGN_IDENTITY="$(CODE_SIGN_IDENTITY)" \
		MACOS_PERL_PATH="$(MACOS_PERL_PATH)" \
		PERL_DIST_PATH="$(PERL_DIST_PATH)" \
		PERL_VERSION="$(PERL_VERSION)" \
		PERL_INSTALL_PREFIX="$(PERL_INSTALL_PREFIX)" \
		IOS_FRAMEWORK_PATH="$(IOS_FRAMEWORK_PATH)" \
		sh "$(CURDIR)/prepare-runtime.sh"
	@if [ "$(IOS_TARGET)" = iphoneos ] || [ "$(IOS_TARGET)" = appletvos ] || [ "$(IOS_TARGET)" = watchos ]; then \
		set -e; \
		profile_plist="$(INSTALL_ROOT)/.embedded-profile.plist"; \
		entitlements="$(INSTALL_ROOT)/.app-entitlements.plist"; \
		security cms -D -i "$(PROVISIONING_PROFILE_PATH)" -o "$$profile_plist"; \
		plutil -extract Entitlements xml1 -o "$$entitlements" "$$profile_plist"; \
		cp "$(PROVISIONING_PROFILE_PATH)" "$(RUNNER_APP)/embedded.mobileprovision"; \
		codesign --force --sign "$(CODE_SIGN_IDENTITY)" --entitlements "$$entitlements" --timestamp=none "$(RUNNER_APP)"; \
		codesign --verify --deep --strict "$(RUNNER_APP)"; \
		rm -f "$$profile_plist" "$$entitlements"; \
	else \
		codesign --force --sign - --timestamp=none "$(RUNNER_APP)"; \
	fi

ifneq ($(filter $(HARNESS_APP),iphone-runner appletv-runner),)
$(RUNNER_EXECUTABLE): $(RUNNER_OBJECT) $(IOS_FRAMEWORK_PATH)/ios.framework/ios
	@mkdir -p "$(dir $@)"
	$(CC) $(FOUNDATION_RUNNER_LDFLAGS) -o "$@" "$(RUNNER_OBJECT)"

$(RUNNER_OBJECT): $(RUNNER_SOURCE)
	@mkdir -p "$(dir $@)"
	$(CC) $(FOUNDATION_RUNNER_FLAGS) -c "$<" -o "$@"
endif

watch-runner-install: $(WATCH_EXTENSION_EXECUTABLE) $(WATCH_HOST_EXECUTABLE)
	@mkdir -p "$(WATCH_APP)/PlugIns"
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'<key>CFBundleExecutable</key><string>watch-runner</string>' \
		'<key>CFBundleIdentifier</key><string>net.pytm.perl.watchrunner</string>' \
		'<key>CFBundleName</key><string>watch-runner</string>' \
		'<key>CFBundlePackageType</key><string>APPL</string>' \
		'<key>CFBundleVersion</key><string>1</string>' \
		'<key>MinimumOSVersion</key><string>$(MIN_VERSION)</string>' \
		'<key>WKWatchKitApp</key><true/>' \
		'</dict></plist>' > "$(WATCH_APP)/Info.plist"
	@cp "$(IOS_SOURCE_DIR)/watch-runner/WatchRunnerExtension-Info.plist" "$(WATCH_EXTENSION)/Info.plist"
	@sed -i '' \
		-e 's/\$$(EXECUTABLE_NAME)/watch-runner-extension/g' \
		-e 's/\$$(PRODUCT_BUNDLE_IDENTIFIER)/net.pytm.perl.watchrunner.extension/g' \
		-e 's/\$$(PRODUCT_NAME)/watch-runner-extension/g' \
		-e 's/\$$(WATCHOS_DEPLOYMENT_TARGET)/$(MIN_VERSION)/g' \
		"$(WATCH_EXTENSION)/Info.plist"
	@TARGET_BUILD_DIR="$(INSTALL_ROOT)/Applications" \
		WRAPPER_NAME="watch-runner-extension.appex" \
		PRODUCT_NAME="watch-runner-extension" \
		TARGET_NAME="watch-runner-extension" \
		PROJECT_DIR="$(CURDIR)" \
		EXPANDED_CODE_SIGN_IDENTITY="-" \
		MACOS_PERL_PATH="$(MACOS_PERL_PATH)" \
		PERL_DIST_PATH="$(PERL_DIST_PATH)" \
		PERL_VERSION="$(PERL_VERSION)" \
		PERL_INSTALL_PREFIX="$(PERL_INSTALL_PREFIX)" \
		IOS_FRAMEWORK_PATH="$(IOS_FRAMEWORK_PATH)" \
		sh "$(CURDIR)/watch-runner/prepare-runtime.sh"
	@codesign --force --sign - --entitlements "$(IOS_SOURCE_DIR)/watch-runner/WatchRunnerExtension.entitlements" --timestamp=none "$(WATCH_EXTENSION)"
	@codesign --force --sign - --entitlements "$(IOS_SOURCE_DIR)/watch-runner/WatchRunnerApp.entitlements" --timestamp=none "$(WATCH_APP)"

$(WATCH_EXTENSION_EXECUTABLE): $(WATCH_OBJC_OBJECT) $(WATCH_SWIFT_OBJECT) $(IOS_FRAMEWORK_PATH)/ios.framework/ios
	@mkdir -p "$(dir $@)"
	$(shell xcrun --sdk "$(IOS_TARGET)" --find swiftc) $(WATCH_LINK_FLAGS) -o "$@" \
		"$(WATCH_OBJC_OBJECT)" "$(WATCH_SWIFT_OBJECT)"

$(WATCH_SWIFT_OBJECT): $(IOS_SOURCE_DIR)/watch-runner/WatchRunnerApp.swift $(IOS_SOURCE_DIR)/watch-runner/WatchRunner-Bridging-Header.h
	@mkdir -p "$(dir $@)"
	$(shell xcrun --sdk "$(IOS_TARGET)" --find swiftc) $(WATCH_SWIFT_FLAGS) -c "$<" -o "$@"

$(WATCH_OBJC_OBJECT): $(IOS_SOURCE_DIR)/watch-runner/WatchRunner.m $(IOS_SOURCE_DIR)/watch-runner/WatchRunner.h
	@mkdir -p "$(dir $@)"
	$(CC) $(WATCH_CFLAGS) -c "$<" -o "$@"

$(WATCH_HOST_OBJECT): $(IOS_SOURCE_DIR)/watch-runner/watch-main.c
	@mkdir -p "$(dir $@)"
	$(CC) $(WATCH_CFLAGS) -c "$<" -o "$@"

$(WATCH_HOST_EXECUTABLE): $(WATCH_HOST_OBJECT)
	@mkdir -p "$(dir $@)"
	$(CC) $(WATCH_CFLAGS) -o "$@" "$<"

clean:
	rm -Rf "$(CURDIR)/Build"
