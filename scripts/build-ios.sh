#!/usr/bin/env bash
# Build iPadRDP for 32-bit iOS (armv7, iPad 4 / iOS 10) on Windows or Linux.
#
# The app is a small Objective-C / UIKit wrapper around a WKWebView. It replaces
# Safari: a home-screen icon that opens the myrdp web remote desktop full screen.
#
# Requirements (set env vars to override, see defaults below):
#   CLANG            clang that can target armv7-apple-ios (LLVM 15+ works)
#   IOS_HEADERS_SDK  iPhoneOS*.sdk with headers (e.g. iPhoneOS10.3.sdk)
#   IOS_LINK_SDK     iPhoneOS*.sdk with real .dylib stubs for armv7
#                    (Xcode 6 era, e.g. iPhoneOS8.1.sdk; newer .tbd SDKs do not
#                    work with the 32-bit linker)
#   LD64             arm-apple-darwin11-ld.exe from coolstar/iOSToolchain4Win
#                    (plus its DLLs next to it)
#   WINTOMAC         wintomac binary (github.com/samaidev/wintomac)
#
# Usage:
#   CLANG=... IOS_HEADERS_SDK=... IOS_LINK_SDK=... LD64=... WINTOMAC=... \
#     bash scripts/build-ios.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG="${CLANG:-clang}"
IOS_HEADERS_SDK="${IOS_HEADERS_SDK:?set IOS_HEADERS_SDK to an iPhoneOS*.sdk with headers}"
IOS_LINK_SDK="${IOS_LINK_SDK:?set IOS_LINK_SDK to an iPhoneOS*.sdk with .dylib stubs (8.1 works)}"
LD64="${LD64:?set LD64 to arm-apple-darwin11-ld.exe (coolstar/iOSToolchain4Win)}"
WINTOMAC="${WINTOMAC:?set WINTOMAC to the wintomac binary}"
ICON="${ICON:-$ROOT/icon/icon.png}"
OUT="${OUT:-$ROOT/dist}"

OBJ="$ROOT/build/obj"
mkdir -p "$OBJ" "$OUT"

CFLAGS=(-target armv7-apple-ios8.0 -isysroot "$IOS_HEADERS_SDK" -fobjc-arc -O2 -fno-exceptions -Wall)

for f in main AppDelegate RootViewController; do
  "$CLANG" "${CFLAGS[@]}" -c "$ROOT/app/$f.m" -o "$OBJ/$f.o"
done

# Old cctools ld64 809 is the only linker that emits 32-bit ARM Mach-O on
# Windows. Its -syslibroot must point at the .dylib-stub SDK.
"$LD64" -arch armv7 -ios_version_min 8.0 \
  -syslibroot "$IOS_LINK_SDK" \
  -F "$IOS_LINK_SDK/System/Library/Frameworks" \
  -L "$IOS_LINK_SDK/usr/lib" \
  -o "$ROOT/build/iPadRDP" \
  "$OBJ/main.o" "$OBJ/AppDelegate.o" "$OBJ/RootViewController.o" \
  "$IOS_LINK_SDK/usr/lib/crt1.o" \
  -framework UIKit -framework WebKit -framework Foundation \
  -framework CoreGraphics -framework QuartzCore -framework Security \
  -lSystem -lobjc

# wintomac re-signs the Mach-O (ldid-style), writes Info.plist + Icon*.png and
# packs Payload/iPadRDP.app into iPadRDP.ipa.
"$WINTOMAC" ios \
  -exe "$ROOT/build/iPadRDP" \
  -id com.samaidev.ipadrdp \
  -name iPadRDP \
  -version "${VERSION:-1.0.0}" \
  -min 8.0 \
  -icon "$ICON" \
  -out "$OUT" \
  -v

echo "built: $OUT/iPadRDP.ipa"
