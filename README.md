# iPadRDP

A native standard RDP client for 32-bit iOS (iPad 4 / iOS 10, armv7), built on
[FreeRDP](https://github.com/FreeRDP/FreeRDP) 2.11 (libfreerdp2 / libwinpr2).

It is **not** a web wrapper: it speaks the standard RDP protocol (default port
3389, NLA/CredSSP, TLS, GDI updates) and connects to any Windows Remote Desktop
host.

## Features

- Bookmark list of computers: tap a row to connect, tap `(i)` to edit, swipe to
  delete, `+` to add.
- Per-computer settings: name, host/IP, port (default 3389), username,
  password, domain, clipboard sync (on/off), ignore certificate checks (on/off).
- Full-screen session:
  - tap = left click, double tap = double click
  - one-finger drag (or long press then move) = left-button drag
  - two-finger drag = mouse wheel
  - toolbar: keyboard, Ctrl/Alt/Win (sticky for the next key), Esc, Tab, Enter,
    Backspace, Del, arrows, F4/F5, right-click toggle, send clipboard
  - hidden text field with the system keyboard; typed text is sent as Unicode
    input, Ctrl/Alt/Win + letter is sent as scancode
- Clipboard (text only, when enabled): remote copy is written to the iPad
  pasteboard; "发送剪贴板" sends the iPad's text to the remote clipboard.

## Layout

- `app/` - Objective-C (ARC) UIKit sources:
  - `Bookmark` - model + NSUserDefaults storage
  - `BookmarkListController`, `BookmarkEditorController` - computer list/editor
  - `RDPSession` - FreeRDP bridge (connection thread, GDI framebuffer, input
    event pipe, cliprdr text clipboard)
  - `RDPSessionViewController` - display, gestures, toolbar, keyboard
- `relay/` - optional `myrdpfwd` TCP forwarder used on the iPad for the old
  aitun HTTP relay (kept for reference).
- `scripts/` - build and install helpers.
- `dist/iPadRDP.ipa` - built package.

## Building

Native dependencies for armv7 (built once, not in this repo):

- FreeRDP 2.11.7 configured with `-DIOS=ON -DBUILD_SHARED_LIBS=OFF
  -DWITH_CLIENT=OFF -DWITH_CLIENT_COMMON=ON -DWITH_SERVER=OFF
  -DWITH_CHANNELS=ON -DWITH_CLIENT_CHANNELS=ON -DBUILTIN_CHANNELS=ON
  -DWITH_WINPR_TOOLS=OFF -DWITH_OPENSSL=ON -DWITH_MBEDTLS=OFF`
  (static `libfreerdp2.a`, `libwinpr2.a`, `libfreerdp-client2.a` and channel libs)
- OpenSSL 1.1.1w static armv7 (`Configure ios-cross no-shared no-asm no-tests`)
- zlib static armv7

Then:

```sh
CLANG=clang IOS_HEADERS_SDK=/path/iPhoneOS10.3.sdk IOS_LINK_SDK=/path/iPhoneOS8.1.sdk \
LD64=/path/ld64.exe WINTOMAC=/path/wintomac \
FREERDP_SRC=/path/FreeRDP-2.11.7 FREERDP_BUILD=/path/freerdp-build \
OPENSSL_ROOT=/path/openssl-root ZLIB_ROOT=/path/zlib-root \
bash scripts/build-ios.sh
```

`scripts/upload-chunks.sh <local-file> <remote-path>` uploads a file to the
iPad over the aitun tunnel in chunks (long single `scp` transfers drop through
the tunnel).

## License

The app code is under the MIT license (see `LICENSE`). `RDPSession.m` adapts
parts of the FreeRDP iOS client (MPL 2.0) and links FreeRDP (Apache 2.0).
