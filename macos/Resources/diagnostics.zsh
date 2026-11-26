#!/bin/zsh
set -u
umask 077
report=$1
route=$2
ssh_args=(-o BatchMode=yes -o ConnectTimeout=5 -o ConnectionAttempts=1 -o ControlPath=none -o ServerAliveInterval=3 -o ServerAliveCountMax=1)
if [[ "$route" == lan:* ]]; then
  ssh_args+=(-o HostName="${route#lan:}" -o ProxyCommand=none)
fi
{
 date -u '+Captured: %Y-%m-%dT%H:%M:%SZ'
 print -r -- "Route: $route"
 /usr/bin/sw_vers
 /usr/sbin/scutil --nwi
 ssh "${ssh_args[@]}" codex-msi 'date -u; uptime; NetworkManager --version; nmcli general status; nmcli device status; systemctl show NetworkManager -p ActiveState -p SubState -p Result -p NRestarts; journalctl -u NetworkManager.service -u wpa_supplicant.service --since "30 minutes ago" -n 150 --no-pager; journalctl -b -k --since "30 minutes ago" -p warning -n 80 --no-pager; ps -C gnome-shell -o pid,comm; systemctl --user show gnome-remote-desktop -p ActiveState -p SubState -p Result; pactl get-default-source; gsettings get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type; gsettings get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout; journalctl --user -u gnome-remote-desktop --since "30 minutes ago" -n 100 --no-pager; journalctl --user -u "msi-display-power*" --since "30 minutes ago" -n 80 --no-pager; journalctl --user _COMM=gnome-shell --since "30 minutes ago" -n 100 --no-pager; journalctl -b -1 _COMM=gnome-shell -n 50 --no-pager; journalctl -b -1 -k -n 80 --no-pager; journalctl -u systemd-suspend.service -u systemd-logind.service --since "30 minutes ago" -n 60 --no-pager' </dev/null
 remote_result=$?
 print -r -- "Remote diagnostics exit: $remote_result"
} > "$report" 2>&1
