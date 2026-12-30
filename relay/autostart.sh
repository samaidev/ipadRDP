#!/bin/sh
# Runs after each sockH3lix jailbreak: sockH3lix executes every file in /etc/rc.d.
# Makes sure SSH and the aitun tunnel are running, even if the LaunchDaemon
# load in the jailbreak tool failed or ran before Wi-Fi was ready.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
LOG=/var/root/autostart.log

ensure() {
    if ! ps ax | grep -q "[s]shd"; then
        echo "$(date) starting sshd" >> "$LOG"
        /usr/libexec/sshd-keygen-wrapper >> "$LOG" 2>&1 &
    fi
    if ! ps ax | grep -q "[a]itun-client"; then
        echo "$(date) loading aitun" >> "$LOG"
        launchctl load -w /Library/LaunchDaemons/com.samaidev.aitun.plist >> "$LOG" 2>&1
    fi
    if [ -f /Library/LaunchDaemons/com.samaidev.myrdpfwd.plist ] && ! ps ax | grep -q "[m]yrdpfwd"; then
        echo "$(date) loading myrdpfwd" >> "$LOG"
        launchctl load -w /Library/LaunchDaemons/com.samaidev.myrdpfwd.plist >> "$LOG" 2>&1
    fi
}

echo "=== $(date) autostart after jailbreak" >> "$LOG"
ensure

# Check again after Wi-Fi is up, in the background so the jailbreak is not blocked.
(
    sleep 20
    ensure
    sleep 40
    ensure
) >/dev/null 2>&1 &
exit 0
