#!/usr/bin/env bash
# Build iPadRDP for 32-bit iOS (armv7, iPad 4 / iOS 10) on Windows or Linux.
#
# iPadRDP is a native standard RDP client: a bookmark list (add/edit/delete
# computers with IP/host, port, user, password, domain and options) plus a
# full-screen RDP session driven by FreeRDP 2.11 (libfreerdp2 / libwinpr2),
# linking OpenSSL 1.1.1 and zlib statically.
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
#   FREERDP_SRC      FreeRDP 2.11.x source tree
#   FREERDP_BUILD    FreeRDP 2.11.x build dir (static libs, ios armv7)
#   OPENSSL_ROOT     dir with include/openssl and lib/libssl.a lib/libcrypto.a
#   ZLIB_ROOT        dir with lib/libz.a
#
# Usage:
#   CLANG=... IOS_HEADERS_SDK=... IOS_LINK_SDK=... LD64=... WINTOMAC=... \
#   FREERDP_SRC=... FREERDP_BUILD=... OPENSSL_ROOT=... ZLIB_ROOT=... \
#     bash scripts/build-ios.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG="${CLANG:-clang}"
IOS_HEADERS_SDK="${IOS_HEADERS_SDK:?set IOS_HEADERS_SDK to an iPhoneOS*.sdk with headers}"
IOS_LINK_SDK="${IOS_LINK_SDK:?set IOS_LINK_SDK to an iPhoneOS*.sdk with .dylib stubs (8.1 works)}"
LD64="${LD64:?set LD64 to arm-apple-darwin11-ld.exe (coolstar/iOSToolchain4Win)}"
WINTOMAC="${WINTOMAC:?set WINTOMAC to the wintomac binary}"
FREERDP_SRC="${FREERDP_SRC:?set FREERDP_SRC to the FreeRDP 2.11 source tree}"
FREERDP_BUILD="${FREERDP_BUILD:?set FREERDP_BUILD to the FreeRDP 2.11 build dir}"
OPENSSL_ROOT="${OPENSSL_ROOT:?set OPENSSL_ROOT to the OpenSSL install dir}"
ZLIB_ROOT="${ZLIB_ROOT:?set ZLIB_ROOT to the zlib install dir}"
ICON="${ICON:-$ROOT/icon/icon.png}"
OUT="${OUT:-$ROOT/dist}"

OBJ="$ROOT/build/obj"
mkdir -p "$OBJ" "$OUT"

CFLAGS=(-target armv7-apple-ios8.0 -isysroot "$IOS_HEADERS_SDK" -fobjc-arc -O2 -fno-exceptions
  -Wall -Wno-deprecated-declarations -Wno-unused-parameter
  -I"$ROOT/app"
  -I"$FREERDP_SRC/include" -I"$FREERDP_SRC/winpr/include"
  -I"$FREERDP_BUILD" -I"$FREERDP_BUILD/include" -I"$FREERDP_BUILD/winpr/include"
  -I"$OPENSSL_ROOT/include")

SOURCES=(main AppDelegate Bookmark BookmarkEditorController BookmarkListController
  RDPSession RDPSessionManager RDPSessionViewController)

OBJS=()
for f in "${SOURCES[@]}"; do
  "$CLANG" "${CFLAGS[@]}" -c "$ROOT/app/$f.m" -o "$OBJ/$f.o"
  OBJS+=("$OBJ/$f.o")
done

CB="$FREERDP_BUILD/channels"
LIBS=(
  "$FREERDP_BUILD/client/common/libfreerdp-client2.a"
  "$CB/cliprdr/client/libcliprdr-client.a"
  "$CB/drdynvc/client/libdrdynvc-client.a"
  "$CB/disp/client/libdisp-client.a"
  "$CB/rdpgfx/client/librdpgfx-client.a"
  "$CB/rdpei/client/librdpei-client.a"
  "$CB/ainput/client/libainput-client.a"
  "$CB/rdpdr/client/librdpdr-client.a"
  "$CB/rdpsnd/client/librdpsnd-client.a"
  "$CB/rdpsnd/client/ios/librdpsnd-client-ios.a"
  "$CB/rdpsnd/client/fake/librdpsnd-client-fake.a"
  "$CB/rdp2tcp/client/librdp2tcp-client.a"
  "$FREERDP_BUILD/libfreerdp/libfreerdp2.a"
  "$FREERDP_BUILD/winpr/libwinpr/libwinpr2.a"
  "$FREERDP_BUILD/rdtk/librdtk/librdtk.a"
  "$OPENSSL_ROOT/lib/libssl.a"
  "$OPENSSL_ROOT/lib/libcrypto.a"
  "$ZLIB_ROOT/lib/libz.a"
  "$CB/cliprdr/client/libcliprdr-client.a"
  "$CB/drdynvc/client/libdrdynvc-client.a"
  "$CB/disp/client/libdisp-client.a"
  "$CB/rdpgfx/client/librdpgfx-client.a"
  "$CB/rdpei/client/librdpei-client.a"
  "$CB/ainput/client/libainput-client.a"
  "$CB/rdpdr/client/librdpdr-client.a"
  "$CB/rdpsnd/client/librdpsnd-client.a"
  "$CB/rdpsnd/client/ios/librdpsnd-client-ios.a"
  "$CB/rdpsnd/client/fake/librdpsnd-client-fake.a"
  "$CB/rdp2tcp/client/librdp2tcp-client.a"
  "$FREERDP_BUILD/client/common/libfreerdp-client2.a"
  "$FREERDP_BUILD/libfreerdp/libfreerdp2.a"
  "$FREERDP_BUILD/winpr/libwinpr/libwinpr2.a"
  "$OPENSSL_ROOT/lib/libssl.a"
  "$OPENSSL_ROOT/lib/libcrypto.a"
  "$ZLIB_ROOT/lib/libz.a"
)

# Old cctools ld64 809 is the only linker that emits 32-bit ARM Mach-O on
# Windows. Its -syslibroot must point at the .dylib-stub SDK.
"$LD64" -arch armv7 -ios_version_min 8.0 \
  -syslibroot "$IOS_LINK_SDK" \
  -F "$IOS_LINK_SDK/System/Library/Frameworks" \
  -L "$IOS_LINK_SDK/usr/lib" \
  -o "$ROOT/build/iPadRDP" \
  "${OBJS[@]}" \
  "$IOS_LINK_SDK/usr/lib/crt1.o" \
  "${LIBS[@]}" \
  -framework UIKit -framework Foundation -framework CoreFoundation \
  -framework CoreGraphics -framework QuartzCore -framework Security \
  -lSystem -lobjc

# wintomac re-signs the Mach-O (ldid-style), writes Info.plist + Icon*.png and
# packs Payload/iPadRDP.app into iPadRDP.ipa.
"$WINTOMAC" ios \
  -exe "$ROOT/build/iPadRDP" \
  -id com.samaidev.ipadrdp \
  -name iPadRDP \
  -version "${VERSION:-1.1.0}" \
  -min 8.0 \
  -icon "$ICON" \
  -scheme ipadrdp \
  -out "$OUT" \
  -v

echo "built: $OUT/iPadRDP.ipa"
