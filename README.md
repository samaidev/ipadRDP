# iPadRDP

A small native iOS app (home-screen icon, full screen, no Safari UI) that opens
the myrdp web remote desktop. Target: **32-bit armv7, iOS 8+ — built and
tested on an iPad 4 (iPad3,4) with iOS 10.3.4 (h3lix)**.

It is a thin Objective-C / UIKit wrapper around a `WKWebView`:

- loads the myrdp URL full screen (status bar hidden, scroll/bounce off, idle
  timer disabled so the screen stays on);
- retries automatically when the server is unreachable, then asks for the URL;
- the URL comes from (in order): the in-app prompt (saved in `NSUserDefaults`),
  `/var/mobile/Media/ipadrdp.txt`, or `config.txt` inside the app bundle.

myrdp itself still runs on the PC that shares its desktop — that machine is the
remote-desktop server. This app only replaces "open Safari and type the URL".

## Layout

```
app/                       Objective-C sources (main, AppDelegate, RootViewController)
icon/icon.png              1024x1024 master icon (wintomac makes the Icon*.png set)
scripts/build-ios.sh       clang + legacy ld64 + wintomac -> dist/iPadRDP.ipa
scripts/install-device.sh  scp the .ipa contents to a jailbroken iPad + uicache
app/config.example.txt     example /var/mobile/Media/ipadrdp.txt
```

## Build on Windows (no Mac)

iOS 32-bit needs a linker that still emits armv7 Mach-O. LLVM's `ld64.lld` does
not, so this project uses the old cctools `arm-apple-darwin11-ld.exe`
(odcctools-809) from [coolstar/iOSToolchain4Win](https://github.com/coolstar/iOSToolchain4Win),
driven by a modern clang for compiling against a real iOS 8.1 SDK (dylib stubs).

Toolchain pieces:

| Piece | Where |
| --- | --- |
| `clang` | LLVM 19 `clang.exe` (any recent LLVM with armv7-apple-ios works) |
| `arm-apple-darwin11-ld.exe` + DLLs | `extern/arm-apple-darwin11-ld.exe` and `extern/*.dll` in coolstar/iOSToolchain4Win |
| Headers SDK | `iPhoneOS10.3.sdk` (e.g. [theos/sdks](https://github.com/theos/sdks)) |
| Link SDK (real `.dylib` stubs) | `iPhoneOS8.1.sdk` (e.g. [itsMaz1n/ios-sdk](https://github.com/itsMaz1n/ios-sdk)) |
| `wintomac` | [samaidev/wintomac](https://github.com/samaidev/wintomac) |

```sh
CLANG=/path/to/llvm/bin/clang \
IOS_HEADERS_SDK=/path/to/iPhoneOS10.3.sdk \
IOS_LINK_SDK=/path/to/iPhoneOS8.1.sdk \
LD64=/path/to/arm-apple-darwin11-ld.exe \
WINTOMAC=/path/to/wintomac \
bash scripts/build-ios.sh
```

This produces `dist/iPadRDP.ipa` (`Payload/iPadRDP.app`, armv7, ldid-signed,
Info.plist + `Icon*.png` written by `wintomac ios`).

## Install on a jailbroken iPad

```sh
IPAD=root@<ipad-ip> URL='https://ipad4.aitun.cc/?t=TOKEN' \
  bash scripts/install-device.sh
```

The script copies the app into `/Applications/iPadRDP.app`, writes the URL to
`/var/mobile/Media/ipadrdp.txt` and runs `uicache`. Tap **iPadRDP** on the home
screen afterwards.

`https` is required by iOS App Transport Security; use the public tunnel URL
(or add an ATS exception to Info.plist yourself if you need plain `http` on a
LAN).

## Notes

- The app bundle is ad-hoc signed (`ldid`-style); it runs on jailbroken devices
  (tested with h3lix), not on stock iOS.
- Re-sign the executable and re-run `wintomac ios` if you change the sources.
- License: MIT.
