#!/usr/bin/env bash
# Upload a local file to the iPad through the aitun tunnel in chunks.
# usage: upload-chunks.sh <local-file> <remote-file> [chunk-size]
set -u
[ -f "$1" ] || { echo "local file not found: $1"; exit 1; }
LOCAL="$1"; REMOTE="$2"; CHUNK="${3:-100000}"
T=/c/Users/Administrator/AppData/Local/Temp
export SSH_ASKPASS=/tmp/askpassdir/askpass.sh SSH_ASKPASS_REQUIRE=force DISPLAY=:0
SSH=(ssh -o HostKeyAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group14-sha1
  -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o PreferredAuthentications=password -o PubkeyAuthentication=no
  -o ConnectTimeout=25 -o ServerAliveInterval=15
  -o "ProxyCommand=$T/aitun.exe ssh-proxy %h %p" root@ipad4.aitun.cc)
REMOTE_DIR="/tmp/rdpup_$$"
"${SSH[@]}" "rm -rf $REMOTE_DIR; mkdir -p $REMOTE_DIR; echo ready" 2>/dev/null | grep -q ready || { echo "cannot reach iPad"; exit 2; }
rm -rf /tmp/upchunks && mkdir -p /tmp/upchunks
split -b "$CHUNK" "$LOCAL" /tmp/upchunks/c
total=$(ls /tmp/upchunks | wc -l)
i=0
for f in /tmp/upchunks/c*; do
  n=$(basename "$f"); want=$(stat -c %s "$f"); got=""
  for try in 1 2 3 4 5 6; do
    out=$("${SSH[@]}" "cat > $REMOTE_DIR/$n; ls -la $REMOTE_DIR/$n" < "$f" 2>/dev/null | grep "$REMOTE_DIR/$n" | awk '{print $5}')
    got="$out"
    [ "$got" = "$want" ] && break
    echo "retry $n attempt $try (got=$got want=$want)"
    sleep 2
  done
  i=$((i+1))
  if [ "$got" != "$want" ]; then echo "FAILED $n got=$got want=$want"; exit 3; fi
  echo "chunk $i/$total ok ($want)"
done
"${SSH[@]}" "cat $REMOTE_DIR/c* > $REMOTE; rm -rf $REMOTE_DIR; ls -la $REMOTE; md5 $REMOTE 2>/dev/null" 2>/dev/null | grep -v Warning
local_md5=$(md5sum "$LOCAL" | awk '{print $1}')
echo "local_md5=$local_md5"
