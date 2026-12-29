#!/usr/bin/env bash
# Build myrdpfwd, the small TCP relay that runs on the iPad.
#
# On the iPad the aitun tunnel forwards its HTTP port (8080) to 127.0.0.1.
# myrdpfwd listens there and forwards to the PC that runs myrdp, so one tunnel
# serves both SSH (22) and the myrdp web page (8080).
#
# Uses the same toolchain env vars as scripts/build-ios.sh:
#   CLANG, IOS_HEADERS_SDK, IOS_LINK_SDK, LD64
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG="${CLANG:-clang}"
IOS_HEADERS_SDK="${IOS_HEADERS_SDK:?set IOS_HEADERS_SDK to an iPhoneOS*.sdk with headers}"
IOS_LINK_SDK="${IOS_LINK_SDK:?set IOS_LINK_SDK to an iPhoneOS*.sdk with .dylib stubs (8.1 works)}"
LD64="${LD64:?set LD64 to arm-apple-darwin11-ld.exe (coolstar/iOSToolchain4Win)}"
WINTOMAC="${WINTOMAC:?set WINTOMAC to the wintomac binary}"
OUT="${OUT:-$ROOT/dist}"

OBJ="$ROOT/build/obj"
mkdir -p "$OBJ" "$OUT"

"$CLANG" -target armv7-apple-ios8.0 -isysroot "$IOS_HEADERS_SDK" -O2 -Wall \
  -c "$ROOT/relay/myrdpfwd.c" -o "$OBJ/myrdpfwd.o"

"$LD64" -arch armv7 -ios_version_min 8.0 \
  -syslibroot "$IOS_LINK_SDK" \
  -L "$IOS_LINK_SDK/usr/lib" \
  -o "$OUT/myrdpfwd" \
  "$OBJ/myrdpfwd.o" \
  "$IOS_LINK_SDK/usr/lib/crt1.o" \
  -lSystem

# The device kills unsigned binaries (Killed: 9); wintomac adds the ldid-style
# pseudo-signature the jailbroken iPad accepts.
"$WINTOMAC" sign -in "$OUT/myrdpfwd" -id com.samaidev.myrdpfwd -ios

echo "built: $OUT/myrdpfwd"
