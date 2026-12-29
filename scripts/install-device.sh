#!/usr/bin/env bash
# Install dist/iPadRDP.ipa on a jailbroken iPad over SSH.
#
# Usage:
#   IPAD=root@192.168.3.214 URL='https://ipad4.aitun.cc/?t=TOKEN' \
#     bash scripts/install-device.sh
#
# The URL is written to /var/mobile/Media/ipadrdp.txt on the device, so the
# token never lives in this repository. SSH password auth is expected; use
# SSH_ASKPASS / an ssh key exactly as with plain ssh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IPAD="${IPAD:?set IPAD, e.g. root@192.168.3.214}"
URL="${URL:?set URL to the myrdp URL, e.g. https://ipad4.aitun.cc/?t=TOKEN}"
SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
          -o HostKeyAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group14-sha1)

APP="$ROOT/build/ipa/Payload/iPadRDP.app"
rm -rf "$ROOT/build/ipa"
mkdir -p "$ROOT/build/ipa"
unzip -oq "$ROOT/dist/iPadRDP.ipa" -d "$ROOT/build/ipa"

# shellcheck disable=SC2086
ssh "${SSH_OPTS[@]}" "$IPAD" 'mkdir -p /Applications/iPadRDP.app'
for f in iPadRDP Info.plist Icon.png Icon@2x.png Icon-72.png Icon-72@2x.png Icon-60.png; do
  # shellcheck disable=SC2086
  scp -O "${SSH_OPTS[@]}" "$APP/$f" "$IPAD:/Applications/iPadRDP.app/$f" >/dev/null
done

# shellcheck disable=SC2086
ssh "${SSH_OPTS[@]}" "$IPAD" "printf '%s\n' '$URL' > /var/mobile/Media/ipadrdp.txt
  chown root:wheel /var/mobile/Media/ipadrdp.txt; chmod 644 /var/mobile/Media/ipadrdp.txt
  chown -R root:wheel /Applications/iPadRDP.app
  chmod 755 /Applications/iPadRDP.app /Applications/iPadRDP.app/iPadRDP
  chmod 644 /Applications/iPadRDP.app/*.png /Applications/iPadRDP.app/Info.plist
  /usr/bin/uicache"

echo "installed iPadRDP on $IPAD; tap the iPadRDP icon on the home screen"
