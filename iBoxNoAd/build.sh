#!/bin/sh
# 在 macOS + Xcode（Command Line Tools 即可）上编译 iBoxNoAd.dylib
set -e
cd "$(dirname "$0")"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "xcrun not found: please run this on macOS with Xcode / Command Line Tools."
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK: $SDK"
xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=12.0 -isysroot "$SDK" \
  -dynamiclib -fobjc-arc -O2 \
  -framework Foundation -framework UIKit \
  -install_name @rpath/iBoxNoAd.dylib \
  -o iBoxNoAd.dylib iBoxNoAd.m

if command -v ldid >/dev/null 2>&1; then
  ldid -S iBoxNoAd.dylib
  echo "signed with ldid"
else
  codesign --force --sign - iBoxNoAd.dylib
  echo "ad-hoc signed with codesign (ldid not found)"
fi

file iBoxNoAd.dylib
lipo -info iBoxNoAd.dylib 2>/dev/null || true
shasum -a 256 iBoxNoAd.dylib > SHA256.txt
cat SHA256.txt
echo "OK -> $(pwd)/iBoxNoAd.dylib"
