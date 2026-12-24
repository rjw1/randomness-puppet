#!/bin/bash
# Standalone deploy of the ipv6_watchdog puppet module's payload, for hosts
# not managed by this puppet repo. The files are copies of the module's, so
# change both together.
#
# Restarts systemd-networkd when IPv6 connectivity drops. See
# modules/ipv6_watchdog/manifests/init.pp for the puppet-managed equivalent.
#
# Usage: sudo ./deploy-ipv6-watchdog.sh [interval]
#   interval - systemd time span, default 5min (e.g. 3min, 90s)
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Must run as root" >&2
  exit 1
fi

INTERVAL="${1:-5min}"

install -o root -g root -m 0755 /dev/stdin /usr/local/sbin/check-ipv6.sh <<'CHECK_IPV6_EOF'
#!/bin/bash
# Check IPv6 connectivity and restart systemd-networkd if it's gone AWOL.
#
# Pings a literal IPv6 address first (no DNS dependency) then falls back
# to a hostname lookup, so a resolver hiccup alone won't trigger a restart.
set -uo pipefail

PING_BIN=$(command -v ping6 || command -v ping)
TARGETS=("2001:4860:4860::8888" "google.com")

for target in "${TARGETS[@]}"; do
  if "$PING_BIN" -6 -c 1 -W 5 "$target" >/dev/null 2>&1; then
    exit 0
  fi
done

logger -t ipv6-watchdog "IPv6 connectivity check failed against: ${TARGETS[*]}; restarting systemd-networkd"
systemctl restart systemd-networkd
CHECK_IPV6_EOF

install -o root -g root -m 0644 /dev/stdin /etc/systemd/system/ipv6-watchdog.service <<'SERVICE_EOF'
[Unit]
Description=Check IPv6 connectivity and restart systemd-networkd if broken
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/check-ipv6.sh
SERVICE_EOF

install -o root -g root -m 0644 /dev/stdin /etc/systemd/system/ipv6-watchdog.timer <<TIMER_EOF
[Unit]
Description=Periodically check IPv6 connectivity

[Timer]
OnBootSec=${INTERVAL}
OnUnitActiveSec=${INTERVAL}
Persistent=true

[Install]
WantedBy=timers.target
TIMER_EOF

systemctl daemon-reload
systemctl enable --now ipv6-watchdog.timer

echo "ipv6-watchdog.timer installed with interval=${INTERVAL}"
systemctl status --no-pager ipv6-watchdog.timer
