#!/bin/zsh
set -eu
umask 077
resource_dir=${0:A:h}
settings="$HOME/Library/Application Support/MSI Remote/settings.zsh"
if [[ ! -r "$settings" ]]; then
  print -u2 "Create the MSI Remote settings file at $settings"
  exit 78
fi
source "$settings"
if [[ -z "${MSI_RDP_USER:-}" || ! "${MSI_RDP_FINGERPRINT:-}" =~ '^[0-9a-fA-F]{64}$' ]]; then
  print -u2 'Set the RDP username and SHA-256 certificate fingerprint in settings.zsh.'
  exit 78
fi
if [[ ! -x "$resource_dir/Viewer.app/Contents/MacOS/sdl-freerdp" ]]; then
  print -u2 'The bundled FreeRDP SDL viewer is missing.'
  exit 78
fi
# Let the OS select a fresh loopback port for this session. The outer
# launcher retries with a new port if SSH loses the race to bind it.
local_rdp_port=$(/usr/bin/perl -MIO::Socket::INET -e '
  my $probe = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 0, Proto => "tcp", Listen => 1) or die $!;
  print $probe->sockport;
')
log_root="$HOME/Library/Logs/MSI Remote"
socket_dir=$(mktemp -d /tmp/msi-desktop.XXXXXX)
session_id=${socket_dir:t}
session_log="$log_root/sessions/$(date -u +%Y%m%dT%H%M%SZ)-$session_id"
mkdir -p "$session_log"
exec > >(tee -a "$session_log/events.log") 2>&1
log_event() { print -r -- "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }
log_event "SESSION_START id=$session_id logs=$session_log"
ssh_control() { /usr/bin/perl -e 'alarm 3; exec @ARGV' ssh -S "$socket_dir/ssh" "$@" codex-msi; }
remember_master() {
  local reply
  reply=$(ssh_control -O check 2>&1) || return 0
  if [[ "$reply" =~ 'Master running \(pid[= ]([0-9]+)\)' ]]; then
    print -r -- "$match[1]" > "$socket_dir/master.pid"
  fi
}
stop_master() {
  ssh_control -O exit >/dev/null 2>&1 && return 0
  local pid='' command=''
  [[ ! -f "$socket_dir/master.pid" ]] || pid=$(cat "$socket_dir/master.pid")
  if [[ "$pid" == <-> ]]; then
    command=$(/bin/ps -p "$pid" -o args= 2>/dev/null || true)
    if [[ "$command" == ssh\ * && "$command" == *" -M -S $socket_dir/ssh "* ]]; then
      log_event "SSH_MASTER_STOP forcing_owned_stalled_master=yes"
      kill -CONT "$pid" >/dev/null 2>&1 || true
      kill -TERM "$pid" >/dev/null 2>&1 || true
    fi
  fi
}
typeset -a MSI_LAN_HOSTS
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin
export XDG_CONFIG_HOME="$resource_dir/config"
export SDL_VIDEO_MAC_FULLSCREEN_SPACES=1
export SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS=0
export SDL_MOUSE_FOCUS_CLICKTHROUGH=1
# Prefer the direct local path, retaining the existing private-network fallback.
ssh_options=()
route=private
route_cache="$HOME/Library/Application Support/MSI Remote/unhealthy-routes"
mkdir -p "$route_cache"
mark_route_failed() {
  if [[ "$route" == lan:* ]]; then
    print -r -- "$(date +%s)" > "$route_cache/${route#lan:}"
    log_event "ROUTE_COOLDOWN route=$route seconds=300"
  fi
}
lan_candidates() {
  local host
  for host in "${MSI_LAN_HOSTS[@]}"; do
    if [[ "$host" == *.local || "$host" == *.local. ]]; then
      # Resolve again on every reconnect so the cooldown follows the address,
      # and a new DHCP lease can be tried immediately.
      /usr/bin/perl -e 'alarm 2; exec @ARGV' /usr/bin/dscacheutil -q host -a name "$host" 2>/dev/null |
        /usr/bin/awk '/^ip_address: / && !seen[$2]++ {print $2}'
    else
      print -r -- "$host"
    fi
  done
}
choose_route() {
  ssh_options=()
  route=private
  local lan_host
  while IFS= read -r lan_host; do
    [[ -n "$lan_host" ]] || continue
    local failed_at=0
    [[ ! -f "$route_cache/$lan_host" ]] || failed_at=$(cat "$route_cache/$lan_host")
    if [[ "$failed_at" == <-> ]] && (( $(date +%s) - failed_at < 300 )); then continue; fi
    if ssh -o BatchMode=yes -o HostName="$lan_host" -o ProxyCommand=none -o ConnectTimeout=2 codex-msi true 2>/dev/null; then
      ssh_options=(-o HostName="$lan_host" -o ProxyCommand=none)
      route="lan:$lan_host"
      break
    fi
  done < <(lan_candidates)
}
choose_route
log_event "ROUTE_SELECTED route=$route"
display_setup_pid=''

viewer_pid=''
audio_setup_pid=''
monitor_pid=''
journal_pid=''
display_prepared=''
connection_mode=desktop
rdp_port=3389
cleanup_started=0
cleanup() {
  local connection_result=${1:-$?}
  if (( cleanup_started )); then
    return
  fi
  cleanup_started=1
  # Cleanup must finish even when termination interrupted a foreground command.
  set +e
  trap - EXIT
  trap '' TERM INT HUP
  log_event "SESSION_END exit=$connection_result"
  [[ -z "$monitor_pid" ]] || kill "$monitor_pid" >/dev/null 2>&1 || true
  # Wait for recovery to stop before closing its master; it may still be creating one.
  [[ -z "$monitor_pid" ]] || wait "$monitor_pid" >/dev/null 2>&1 || true
  [[ -z "$journal_pid" ]] || kill "$journal_pid" >/dev/null 2>&1 || true
  [[ -z "$display_setup_pid" ]] || kill "$display_setup_pid" >/dev/null 2>&1 || true
  [[ -z "$audio_setup_pid" ]] || kill "$audio_setup_pid" >/dev/null 2>&1 || true
  [[ -z "$viewer_pid" ]] || kill "$viewer_pid" >/dev/null 2>&1 || true
  if [[ -n "$display_prepared" ]]; then
    /bin/zsh "$resource_dir/diagnostics.zsh" "$session_log/disconnect.txt" "$route" || true
    ssh -o BatchMode=yes -o ConnectTimeout=4 -o ServerAliveInterval=3 -o ServerAliveCountMax=1 -S "$socket_dir/ssh" codex-msi "python3 - restore $session_id" < "$resource_dir/display_session.py" || true
  else
    log_event "NO_DISPLAY_STATE_TO_RESTORE"
  fi
  stop_master
  rm -rf "$socket_dir"
  if [[ -f "$session_log/viewer.log" ]]; then
    log_event "VIEWER_LOG_TAIL"
    tail -n 60 "$session_log/viewer.log"
  fi
  log_event "DIAGNOSTICS_SAVED path=$session_log"
}
trap cleanup EXIT
trap 'cleanup 143; exit 143' TERM INT HUP
log_event "SSH_TUNNEL_CONNECTING"
ssh "${ssh_options[@]}" -M -S "$socket_dir/ssh" -fNT -o BatchMode=yes -o ExitOnForwardFailure=yes -o ConnectTimeout=5 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 codex-msi
remember_master
log_event "SSH_TUNNEL_READY"
ssh -S "$socket_dir/ssh" codex-msi 'mkdir -p ~/.local/share/msi-remote; cat > ~/.local/share/msi-remote/rdp_route.py' < "$resource_dir/rdp_route.py"
probe_mode() { /usr/bin/perl -e 'alarm 3; exec @ARGV' ssh -o BatchMode=yes -o ConnectTimeout=3 -o ServerAliveInterval=3 -o ServerAliveCountMax=1 -S "$socket_dir/ssh" codex-msi 'python3 ~/.local/share/msi-remote/rdp_route.py'; }
ssh -S "$socket_dir/ssh" codex-msi 'cat > ~/.local/share/msi-remote/reset_rdp.py' < "$resource_dir/reset_rdp.py"
connection_mode=$(probe_mode)
mode_file="$HOME/Library/Application Support/MSI Remote/start-mode"
if [[ -f "$mode_file" && "$(cat "$mode_file")" == login ]]; then connection_mode=login; fi
while [[ "$connection_mode" != desktop && "$connection_mode" != login ]]; do
  log_event "WAITING_FOR_DESKTOP_OR_REMOTE_LOGIN"
  sleep 3
  connection_mode=$(probe_mode)
done
[[ "$connection_mode" != login ]] || rdp_port=3391
ssh_control -O forward -L "127.0.0.1:$local_rdp_port:127.0.0.1:$rdp_port"
log_event "RDP_ROUTE mode=$connection_mode port=$rdp_port"
ssh -S "$socket_dir/ssh" codex-msi "journalctl -f -n 0 -o short-iso _COMM=gnome-shell + _SYSTEMD_USER_UNIT=gnome-remote-desktop.service + _SYSTEMD_USER_UNIT=msi-display-power-$session_id.service + _SYSTEMD_UNIT=systemd-suspend.service + _SYSTEMD_UNIT=NetworkManager.service + _SYSTEMD_UNIT=wpa_supplicant.service + _TRANSPORT=kernel" </dev/null > "$session_log/ubuntu-live.log" 2>&1 &
journal_pid=$!
/bin/zsh "$resource_dir/diagnostics.zsh" "$session_log/connect.txt" "$route" || true
ssh -S "$socket_dir/ssh" codex-msi 'mkdir -p ~/.local/share/msi-remote; cat > ~/.local/share/msi-remote/display_power.py' < "$resource_dir/display_power.py"
if [[ "$connection_mode" == desktop ]]; then
  ssh -S "$socket_dir/ssh" codex-msi "python3 - prepare $session_id" < "$resource_dir/display_session.py"
  display_prepared=yes
fi
export MSI_REMOTE_RECONNECT_SIGNAL="$socket_dir/reconnect.request"
password=$(ssh -S "$socket_dir/ssh" codex-msi 'cat ~/.local/share/gnome-remote-desktop/mac-client-password')
[[ -n "$password" ]]
printf '%s\n' "/v:127.0.0.1:$local_rdp_port" "/u:$MSI_RDP_USER" "/p:$password" "/cert:fingerprint:sha256:$MSI_RDP_FINGERPRINT" '/t:MSI Laptop' '/f' '+auto-reconnect' '/auto-reconnect-max-retries:0' '/timeout:5000' '-dynamic-resolution' '/smart-sizing:2880x1800' '-grab-keyboard' '-grab-mouse' '-gestures' '/bpp:32' '/network:lan' '/gfx:AVC444:on' '/scale-desktop:200' '+clipboard' '/sound:sys:mac' '/microphone:sys:mac,format:1' '/log-level:INFO' | "$resource_dir/Viewer.app/Contents/MacOS/sdl-freerdp" /args-from:stdin > "$session_log/viewer.log" 2>&1 &
viewer_pid=$!
log_event "VIEWER_STARTED pid=$viewer_pid"
(
  trap - EXIT
  pause_pid=''
  resume_pid=''
  recovery_journal_pid=''
  trap 'for child in "$pause_pid" "$resume_pid" "$recovery_journal_pid"; do [[ -z "$child" ]] || kill "$child" >/dev/null 2>&1 || true; done; exit 0' TERM INT HUP
  recover_needed=no
  health_misses=0
  while kill -0 "$viewer_pid" 2>/dev/null; do
    if ! ssh_control -O check </dev/null >/dev/null 2>&1; then
      log_event "TUNNEL_LOST viewer_kept_open=yes"
      mark_route_failed
      touch "$MSI_REMOTE_RECONNECT_SIGNAL"
      stop_master
      while kill -0 "$viewer_pid" 2>/dev/null; do
        choose_route
        if ssh "${ssh_options[@]}" -M -S "$socket_dir/ssh" -fNT -o BatchMode=yes -o ConnectTimeout=4 -o ExitOnForwardFailure=yes -o ServerAliveInterval=5 -o ServerAliveCountMax=2 codex-msi; then
          remember_master
          log_event "SSH_RESTORED route=$route waiting_for_safe_rdp_recovery=yes"
          recover_needed=yes
          break
        fi
        log_event "TUNNEL_WAIT retry_in=3"
        sleep 3 &
        pause_pid=$!; wait "$pause_pid" || true; pause_pid=''
      done
    fi
    [[ ! -f "$MSI_REMOTE_RECONNECT_SIGNAL" ]] || recover_needed=yes
    if [[ "$connection_mode" == desktop ]]; then
      probe_result=0
      available_mode=$(probe_mode) || probe_result=$?
      if [[ -z "$available_mode" ]]; then
        (( health_misses += 1 ))
        log_event "HEALTH_PROBE_MISSED consecutive=$health_misses threshold=3 status=$probe_result"
        if (( health_misses < 3 )); then
          sleep 1 &
          pause_pid=$!; wait "$pause_pid" || true; pause_pid=''
          continue
        fi
        log_event "ROUTE_UNRESPONSIVE health_deadline_seconds=3"
        mark_route_failed
        touch "$MSI_REMOTE_RECONNECT_SIGNAL"
        stop_master
        continue
      fi
      if (( health_misses > 0 )); then log_event "HEALTH_PROBE_RECOVERED missed=$health_misses tunnel_preserved=yes"; fi
      health_misses=0
      if [[ "$available_mode" == login ]]; then
        connection_mode=login
        recover_needed=yes
        touch "$MSI_REMOTE_RECONNECT_SIGNAL"
      fi
    fi
    if [[ "$recover_needed" == yes ]]; then
      ssh_control -O cancel -L "127.0.0.1:$local_rdp_port:127.0.0.1:$rdp_port" >/dev/null 2>&1 || true
      ready=yes
      if [[ "$connection_mode" == desktop ]]; then
        log_event "RDP_RECOVERY closing_abandoned_session=yes"
        ssh -o ServerAliveInterval=3 -o ServerAliveCountMax=1 -S "$socket_dir/ssh" codex-msi 'python3 ~/.local/share/msi-remote/reset_rdp.py' || ready=no
      fi
      if [[ "$ready" == yes ]]; then
        [[ "$connection_mode" != login ]] || rdp_port=3391
        if ssh_control -O forward -L "127.0.0.1:$local_rdp_port:127.0.0.1:$rdp_port"; then
          log_event "TUNNEL_RESTORED route=$route mode=$connection_mode port=$rdp_port"
          rm -f "$MSI_REMOTE_RECONNECT_SIGNAL"
          recover_needed=no
          if [[ "$connection_mode" == desktop ]]; then
            ssh -S "$socket_dir/ssh" codex-msi "python3 - resume $session_id" < "$resource_dir/display_session.py" >> "$session_log/events.log" 2>&1 &
            resume_pid=$!
          fi
          [[ -z "$journal_pid" ]] || kill "$journal_pid" 2>/dev/null || true
          [[ -z "$recovery_journal_pid" ]] || kill "$recovery_journal_pid" 2>/dev/null || true
          ssh -S "$socket_dir/ssh" codex-msi "journalctl -f -n 20 -o short-iso _COMM=gnome-shell + _SYSTEMD_USER_UNIT=gnome-remote-desktop.service + _SYSTEMD_USER_UNIT=msi-display-power-$session_id.service + _SYSTEMD_UNIT=systemd-suspend.service + _SYSTEMD_UNIT=NetworkManager.service + _SYSTEMD_UNIT=wpa_supplicant.service + _TRANSPORT=kernel" </dev/null >> "$session_log/ubuntu-live.log" 2>&1 &
          recovery_journal_pid=$!
        fi
      else
        log_event "RDP_RECOVERY deferred_until_previous_session_is_gone=yes"
      fi
    fi
    sleep 1 &
    pause_pid=$!; wait "$pause_pid" || true; pause_pid=''
  done
) > "$session_log/health.log" 2>&1 &
monitor_pid=$!
if [[ "$connection_mode" == desktop ]]; then
  ssh -S "$socket_dir/ssh" codex-msi "python3 - activate $session_id" < "$resource_dir/display_session.py" &
  display_setup_pid=$!
fi
# The remote microphone exists only while this desktop session is connected.
ssh -S "$socket_dir/ssh" codex-msi 'for attempt in $(seq 1 600); do if pactl list short sources | grep -q grd_remote_audio_source; then pactl set-default-source grd_remote_audio_source; exit; fi; sleep 0.5; done; echo "Remote microphone did not appear" >&2; exit 1' &
audio_setup_pid=$!
viewer_result=0
wait "$viewer_pid" || viewer_result=$?
log_event "VIEWER_EXIT code=$viewer_result"
# GNOME uses the same RDP reason for Stop Sharing and ending the Ubuntu login.
# Only a retired desktop needs the login fallback; an intentional stop must stay stopped.
if grep -q 'SERVER_REQUESTED_SESSION_END' "$session_log/viewer.log"; then
  sleep 1
  available_mode=$(probe_mode) || available_mode=unknown
  if [[ "$available_mode" == login || "$available_mode" == waiting ]]; then
    log_event "SERVER_SESSION_ENDED next=remote_login mode=$available_mode"
    exit 75
  fi
  log_event "REMOTE_SHARING_STOPPED reconnect=no mode=$available_mode"
  exit 0
fi
# Viewer closure is final; a transport failure asks the launcher to wait and retry.
if (( viewer_result == 0 )); then exit 0; fi
if grep -Eq 'ERRCONNECT_LOGON_FAILURE|STATUS_LOGON_FAILURE|ERRCONNECT_AUTHENTICATION_FAILED|certificate.*(mismatch|verification failed)' "$session_log/viewer.log"; then exit 78; fi
if grep -Eq 'Network disconnect!|ERRCONNECT_CONNECT_TRANSPORT_FAILED|ERRCONNECT_CONNECT_FAILED|ERRCONNECT_CONNECT_TIMEOUT' "$session_log/viewer.log"; then exit 75; fi
if grep -q 'ERRCONNECT_CONNECT_CANCELLED' "$session_log/viewer.log"; then exit 0; fi
exit 75
