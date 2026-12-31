SHELL := /bin/sh

ifeq ($(strip $(IOS_TARGET)),)
$(error IOS_TARGET is required; use iphoneos, iphonesimulator, appletvos, appletvsimulator, watchos, or watchsimulator)
endif
CONFIGURATION ?= Release
PERL_BUILD_DIR ?= $(abspath $(CURDIR)/../local)
PERL_VERSION ?= 5.$(shell awk '/define[ 	]+PERL_VERSION/ {print $$3}' $(CURDIR)/../patchlevel.h).$(shell awk '/define[ 	]+PERL_SUBVERSION/ {print $$3}' $(CURDIR)/../patchlevel.h)
SIMULATOR_TARGETS := iphonesimulator appletvsimulator watchsimulator
ARCHS ?= $(if $(filter $(IOS_TARGET),$(SIMULATOR_TARGETS)),$(shell uname -m),$(if $(filter watchos,$(IOS_TARGET)),armv7k,arm64))
MIN_VERSION ?= $(shell sdk_path=$$(xcrun --sdk "$(IOS_TARGET)" --show-sdk-path) && /usr/libexec/PlistBuddy -c 'Print :SupportedTargets:$(IOS_TARGET):MinimumDeploymentTarget' "$$sdk_path/SDKSettings.plist")

IOS_SOURCE_DIR := $(CURDIR)/ios
IOS_CORE_DIR := $(CURDIR)/core
IOS_BUILD_DIR ?= $(CURDIR)/Build/Products/$(CONFIGURATION)-$(IOS_TARGET)
IOS_FRAMEWORK_OUTPUT_DIR ?= $(IOS_BUILD_DIR)/ios.framework
IOS_OBJECT_DIR ?= $(CURDIR)/Build/Objects/$(CONFIGURATION)-$(IOS_TARGET)
SDKROOT ?= $(shell xcrun --sdk "$(IOS_TARGET)" --show-sdk-path)
ifeq ($(origin CC),default)
CC := $(shell xcrun --sdk "$(IOS_TARGET)" --find clang)
endif
IOS_GENERATED_SOURCE := $(PERL_BUILD_DIR)/ext/ios/ios.m

ifeq ($(IOS_TARGET),appletvos)
PLATFORM_MIN_FLAG := -mtvos-version-min=$(MIN_VERSION)
else ifeq ($(IOS_TARGET),appletvsimulator)
PLATFORM_MIN_FLAG := -mtvos-simulator-version-min=$(MIN_VERSION)
else ifeq ($(IOS_TARGET),watchos)
PLATFORM_MIN_FLAG := -mwatchos-version-min=$(MIN_VERSION)
else ifeq ($(IOS_TARGET),watchsimulator)
PLATFORM_MIN_FLAG := -mwatchos-simulator-version-min=$(MIN_VERSION)
else ifeq ($(IOS_TARGET),iphoneos)
PLATFORM_MIN_FLAG := -mios-version-min=$(MIN_VERSION)
else ifeq ($(IOS_TARGET),iphonesimulator)
PLATFORM_MIN_FLAG := -mios-simulator-version-min=$(MIN_VERSION)
else
$(error Unsupported IOS_TARGET '$(IOS_TARGET)')
endif

FRAMEWORK_OTHER_CFLAGS ?= $(if $(filter $(IOS_TARGET),$(SIMULATOR_TARGETS)),-DNO_LOCALE)
FRAMEWORK_BUNDLE_IDENTIFIER ?= net.pytm.perl.ios

FRAMEWORK_OBJECTS := \
	$(IOS_OBJECT_DIR)/PerlCtrl.o \
	$(IOS_OBJECT_DIR)/AppMain.o \
	$(IOS_OBJECT_DIR)/NativeMethods.o \
	$(IOS_OBJECT_DIR)/ios.o \
	$(IOS_OBJECT_DIR)/perlxsi.o \
	$(IOS_OBJECT_DIR)/ios_perlio.o
FRAMEWORK_HEADERS := \
	$(IOS_SOURCE_DIR)/NativeMethods.h \
	$(IOS_SOURCE_DIR)/AppMain.h \
	$(IOS_SOURCE_DIR)/PerlCtrl.h \
	$(IOS_SOURCE_DIR)/ios.h \
	$(IOS_SOURCE_DIR)/PerlImports.h \
	$(IOS_SOURCE_DIR)/perlxsi.h \
	$(IOS_SOURCE_DIR)/CPAN/ppport.h

COMMON_FLAGS := -arch $(ARCHS) -isysroot "$(SDKROOT)" $(PLATFORM_MIN_FLAG) \
	-fobjc-abi-version=2 -fobjc-legacy-dispatch -fobjc-weak -fno-common \
	-DHAVE_CONFIG_H=1 -DMAKE_NATIVE=1 -DIOS_EMBEDDED=1 -DPERL_IOS=1 -DCLEANUP=1 \
	-I"$(PERL_BUILD_DIR)" -I"$(IOS_SOURCE_DIR)" -I"$(IOS_CORE_DIR)" \
	-I"$(CURDIR)" \
	-I"$(SDKROOT)/usr/include"
CFLAGS ?= $(COMMON_FLAGS) -O$(if $(filter Debug,$(CONFIGURATION)),0,2) $(FRAMEWORK_OTHER_CFLAGS)
LDFLAGS ?= $(COMMON_FLAGS) -dynamiclib -L"$(PERL_BUILD_DIR)" -lperl \
	-framework Foundation -Wl,-adhoc_codesign \
	-install_name "@rpath/ios.framework/ios"

.PHONY: all framework clean check-inputs

all: framework

check-inputs:
	@test -f "$(PERL_BUILD_DIR)/config.h" || \
		{ echo >&2 "Missing configured Perl build tree: $(PERL_BUILD_DIR)"; exit 1; }
	@test -f "$(PERL_BUILD_DIR)/libperl.dylib" || \
		{ echo >&2 "Missing $(PERL_BUILD_DIR)/libperl.dylib"; exit 1; }
	@test -f "$(IOS_GENERATED_SOURCE)" || \
		{ echo >&2 "Missing generated iOS XS source: $(IOS_GENERATED_SOURCE)"; exit 1; }

framework: check-inputs $(IOS_FRAMEWORK_OUTPUT_DIR)/ios
	@mkdir -p "$(IOS_FRAMEWORK_OUTPUT_DIR)/Headers"
	@cp "$(IOS_SOURCE_DIR)/Info.plist" "$(IOS_FRAMEWORK_OUTPUT_DIR)/Info.plist"
	@sed -i '' 's|\$$(PRODUCT_BUNDLE_IDENTIFIER)|$(FRAMEWORK_BUNDLE_IDENTIFIER)|' "$(IOS_FRAMEWORK_OUTPUT_DIR)/Info.plist"
	@cp $(FRAMEWORK_HEADERS) "$(IOS_FRAMEWORK_OUTPUT_DIR)/Headers/"
	@codesign --force --sign - --timestamp=none "$(IOS_FRAMEWORK_OUTPUT_DIR)"

$(IOS_FRAMEWORK_OUTPUT_DIR)/ios: $(FRAMEWORK_OBJECTS)
	@mkdir -p "$(IOS_FRAMEWORK_OUTPUT_DIR)"
	$(CC) $(LDFLAGS) -o "$@" $(FRAMEWORK_OBJECTS)

$(IOS_OBJECT_DIR)/%.o: $(IOS_SOURCE_DIR)/%.c
	@mkdir -p "$(@D)"
	$(CC) -x objective-c $(CFLAGS) -c "$<" -o "$@"

$(IOS_OBJECT_DIR)/%.o: $(IOS_SOURCE_DIR)/%.m
	@mkdir -p "$(@D)"
	$(CC) $(CFLAGS) -c "$<" -o "$@"

$(IOS_OBJECT_DIR)/ios.o: $(IOS_GENERATED_SOURCE)
	@mkdir -p "$(@D)"
	$(CC) $(CFLAGS) -c "$<" -o "$@"

$(IOS_OBJECT_DIR)/ios_perlio.o: $(IOS_CORE_DIR)/ios_perlio.c
	@mkdir -p "$(@D)"
	$(CC) -x objective-c $(CFLAGS) -c "$<" -o "$@"

clean:
	rm -Rf "$(IOS_FRAMEWORK_OUTPUT_DIR)" "$(IOS_OBJECT_DIR)"
