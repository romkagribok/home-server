#!/bin/bash
# Read-back of the home server setup (docs/runbook.md). Changes nothing.
# Run from the admin Mac: scripts/check.sh [host]   (default host: homeserver)
# Exit code: 0 if every check passes, 1 otherwise.
set -u
host=${1:-homeserver}

ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" 'zsh -s' <<'REMOTE'
export PATH=/opt/homebrew/bin:$PATH
fail=0
# check <name> <regex> <command...>: passes when the command's output matches the regex
check() {
  local name=$1 re=$2; shift 2
  local out; out=$("$@" 2>&1)
  if print -r -- "$out" | grep -qE -- "$re"; then print "ok    $name"
  else print "FAIL  $name: $(print -r -- "$out" | head -1)"; fail=1; fi
}
# refute <name> <regex> <command...>: passes when the output does NOT match
refute() {
  local name=$1 re=$2; shift 2
  local out; out=$("$@" 2>&1)
  if print -r -- "$out" | grep -qE -- "$re"; then print "FAIL  $name: $(print -r -- "$out" | grep -E -- "$re" | head -1)"; fail=1
  else print "ok    $name"; fi
}
self_json() { tailscale status --json --peers=false | sed -n '/"Self"/,/^  }/p'; }

check  "never sleeps"            'SleepDisabled[[:space:]]+1'        pmset -g
check  "automatic login"         "Automatic login user: $USER"       sysadminctl -autologin status
check  "screen locks at once"    'screenLock delay is immediate'     sysadminctl -screenLock status
check  "startup chime muted"     '%01'                               nvram StartupMute
check  "ssh: no passwords"       '^PasswordAuthentication no'        cat /etc/ssh/sshd_config.d/000-keys-only.conf
check  "ssh: no kbd-interactive" '^KbdInteractiveAuthentication no'  cat /etc/ssh/sshd_config.d/000-keys-only.conf
check  "tailscale online"        '"Online": true'                    self_json
refute "tailscale key expiry off" 'KeyExpiry'                        self_json
check  "colima running"          'colima is running'                 colima status
check  "VM mounts only /opt/srv" 'location: /opt/srv'                grep -A2 '^mounts:' $HOME/.colima/default/colima.yaml
check  "VM mount read-only"      'writable: false'                   grep -A2 '^mounts:' $HOME/.colima/default/colima.yaml
check  "caddy up"                '^Up'                               docker ps --filter name='^caddy$' --format '{{.Status}}'
refute "no port published beyond loopback" '0\.0\.0\.0|:::'          docker ps --format '{{.Ports}}'
check  "private door served"     'proxy http://127.0.0.1:8080'       tailscale serve status
if command -v cloudflared >/dev/null; then
  check "cloudflared running"     '^[0-9]+'                          pgrep -x cloudflared
  check "cloudflare tunnel connected" '"readyConnections":[1-9]'     curl -s --max-time 5 http://127.0.0.1:20241/ready
fi
print -r -- "--    FileVault: $(fdesetup status)"
print -r -- "--    cloudflare door: $(command -v cloudflared >/dev/null && print installed || print not installed)"
print -r -- "--    public door (funnel → 127.0.0.1:8081): $(tailscale funnel status 2>&1 | grep -q 127.0.0.1:8081 && print on || print off)"
print -r -- "--    non-loopback TCP listeners (expect sshd, screensharing, tailscaled, limactl *:53):"
lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 && $9 !~ /^127\.0\.0\.1:/ {print "        " $1, $9}' | sort -u
exit $fail
REMOTE
remote=$?

# From outside the server: sshd must refuse anything but keys.
out=$(ssh -o BatchMode=yes -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive "$host" true 2>&1)
if grep -q 'Permission denied (publickey)' <<<"$out"; then echo "ok    ssh refuses passwords from outside"
else echo "FAIL  ssh refuses passwords from outside: $out"; remote=1; fi
exit $remote
