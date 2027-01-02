#!/bin/sh
set -eu

app_path="$TARGET_BUILD_DIR/$WRAPPER_NAME"
runtime_path="$app_path/perl5"
frameworks_path="$app_path/Frameworks"
source_version_path="$PERL_DIST_PATH/$PERL_VERSION"
source_site_perl_path="$PERL_DIST_PATH/site_perl/$PERL_VERSION"
core_path="$runtime_path/$PERL_VERSION/darwin-thread-multi-2level/CORE"

if [ ! -d "$source_version_path" ]; then
    echo >&2 "Missing Perl runtime version directory: $source_version_path"
    exit 1
fi
if [ ! -d "$source_site_perl_path" ]; then
    echo >&2 "Missing Perl site_perl version directory: $source_site_perl_path"
    exit 1
fi

rm -rf "$runtime_path" "$frameworks_path/ios.framework" \
    "$frameworks_path/ios.framework.dSYM" "$frameworks_path/libperl.dylib" \
    "$frameworks_path/libperl.dylib.dSYM"
mkdir -p "$runtime_path" "$frameworks_path"
mkdir -p "$runtime_path/site_perl"
cp -R "$source_version_path" "$runtime_path/"
cp -R "$source_site_perl_path" "$runtime_path/site_perl/"
if [ "${CONFIGURATION:-Release}" = Debug ]; then
    if [ -d "$core_path/libperl.dylib.dSYM" ]; then
        mv "$core_path/libperl.dylib.dSYM" "$frameworks_path/"
    fi
else
    rm -rf "$core_path/libperl.dylib.dSYM"
fi
mv "$core_path/libperl.dylib" "$frameworks_path/"
cp -R "$IOS_FRAMEWORK_PATH/ios.framework" "$frameworks_path/"

exec "$MACOS_PERL_PATH" "$PROJECT_DIR/fix_ios_dylibs.pl" \
    "$PRODUCT_NAME" "$TARGET_BUILD_DIR" "$TARGET_NAME" \
    "$PERL_INSTALL_PREFIX" "$EXPANDED_CODE_SIGN_IDENTITY" "$app_path"
