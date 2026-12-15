#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Compile/run native mock tests first. They do not run the supplied app.
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
  -Wno-unused-const-variable -framework Foundation tests/HookTests.m \
  -o build/HookTests
./build/HookTests
# Compile the production constructor into a native library, then load it in a
# non-target fixture. This tests load safety, not iOS injection or ad removal.
xcrun --sdk macosx clang -dynamiclib -fobjc-arc -fblocks -Wall -Wextra -Werror \
  -framework Foundation src/PlaybackNoAds.m -o build/LoadSmoke.dylib
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -Werror \
  -framework Foundation tests/LoadSmoke.m -o build/LoadSmokeHost
DYLD_INSERT_LIBRARIES="$PWD/build/LoadSmoke.dylib" ./build/LoadSmokeHost
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -dynamiclib -fobjc-arc -fblocks -O2 \
  -Wall -Wextra -Werror -framework Foundation \
  -install_name @rpath/iBoxPlaybackNoAds.dylib \
  src/PlaybackNoAds.m -o build/iBoxPlaybackNoAds.dylib
codesign --force --sign - --timestamp=none build/iBoxPlaybackNoAds.dylib
codesign --verify --strict build/iBoxPlaybackNoAds.dylib
file build/iBoxPlaybackNoAds.dylib | tee build/architecture.txt
lipo -info build/iBoxPlaybackNoAds.dylib
test "$(lipo -archs build/iBoxPlaybackNoAds.dylib)" = "arm64"
otool -l build/iBoxPlaybackNoAds.dylib > build/load-commands.txt
otool -L build/iBoxPlaybackNoAds.dylib > build/dependencies.txt
shasum -a 256 build/iBoxPlaybackNoAds.dylib > build/SHA256.txt
