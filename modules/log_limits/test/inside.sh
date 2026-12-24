#!/bin/bash
# Runs inside the container started by run.sh.
set -uo pipefail

mkdir /work
tar -C /repo --exclude=vendor/bundle --exclude=.git --exclude=.bundle -cf - . | tar -C /work -xf -
cd /work
(bundle config set path /gems && bundle install --quiet --jobs 4) >/dev/null 2>&1 &
(apt-get update -qq && apt-get install -qq -y logrotate rsyslog) >/dev/null 2>&1
wait
# There is no systemd here, so record what would have been restarted.
printf '#!/bin/sh\necho "$@" >> /tmp/systemctl\n' > /usr/bin/systemctl
chmod 755 /usr/bin/systemctl
printf '#!/bin/sh\n' > /usr/lib/rsyslog/rsyslog-rotate

failed=0
result() { if [ "$1" = 0 ]; then echo "ok: $2"; else echo "FAIL: $2"; failed=1; fi; }
apply() { bundle exec puppet apply --color=false --detailed-exitcodes --modulepath=modules:vendor/modules -e 'include log_limits' 2>&1; }

apply | grep -E '^Error'
[ "${PIPESTATUS[0]}" = 2 ]; result $? "first run makes changes without errors"
[ "$(cat /tmp/systemctl 2>/dev/null)" = "restart systemd-journald" ]; result $? "journald restarted once"
grep -qx 'SystemMaxUse=1G' /etc/systemd/journald.conf.d/size.conf; result $? "journal capped at 1G"
apply > /dev/null; result $? "second run changes nothing"
[ "$(grep -c maxsize /etc/logrotate.d/rsyslog)" = 1 ]; result $? "maxsize set once"
! logrotate -d /etc/logrotate.conf 2>&1 | grep -qi '^error'; result $? "logrotate accepts the config"

# Say both logs were rotated today, so only their size can trigger it.
truncate -s 201M /var/log/syslog
truncate -s 1M /var/log/auth.log
now=$(date +%Y-%-m-%-d-%H:%M:%S)
printf 'logrotate state -- version 2\n"/var/log/syslog" %s\n"/var/log/auth.log" %s\n' "$now" "$now" > /tmp/state
logrotate -s /tmp/state /etc/logrotate.conf
[ -f /var/log/syslog.1 ]; result $? "a log over 200M is rotated before the week is up"
[ ! -f /var/log/auth.log.1 ]; result $? "a small log waits for the week to end"

exit $failed
