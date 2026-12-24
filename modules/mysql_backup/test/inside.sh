#!/bin/bash
# Runs inside the container started by run.sh.
set -uo pipefail

mkdir /work
tar -C /repo --exclude=vendor/bundle --exclude=.git --exclude=.bundle -cf - . | tar -C /work -xf -
cd /work || exit 1
(bundle config set path /gems && bundle install --quiet --jobs 4) >/tmp/bundle.log 2>&1 &
(apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq mariadb-server openssh-server rsync python3 faketime) >/tmp/apt.log 2>&1 || cat /tmp/apt.log
wait

passed=0
failed=0
check() { # <description> <command...>
  local what=$1
  shift
  if "$@"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: $what"
  fi
}
count() { find "$1" -name '*.sql.gz' 2>/dev/null | wc -l; }
has() { [ "$(count "$1")" = "$2" ]; }
on() { faketime "$1 03:30:00" /usr/local/sbin/mysql-backup >/tmp/out 2>&1; }
fails_on() { ! on "$1"; }

ssh-keygen -A >/dev/null
mkdir -p /run/sshd /etc/automysqlbackup
touch /etc/automysqlbackup/databases.conf /etc/cron.daily/databases-automysqlbackup
/usr/sbin/sshd
useradd -m -s /bin/bash offsite
install -d -o offsite /home/offsite/.ssh /home/offsite/backups

cat > /tmp/test.pp <<PP
class { 'mysql_backup':
  keep_daily      => 3,
  keep_weekly     => 2,
  keep_monthly    => 2,
  remote          => 'offsite@localhost',
  remote_dir      => 'mysql',
  remote_host_key => '$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)',
}
PP
# There is no systemd here, so leave out the timer and the daemon-reload.
apply() { bundle exec puppet apply --color=false --modulepath=modules:vendor/modules --tags "$1" /tmp/test.pp 2>&1 | grep -E '^Error'; }
apply file
apply mysql_backup-ssh-keygen
check 'puppet installed the script' test -x /usr/local/sbin/mysql-backup
check 'puppet made a key' test -f /etc/mysql-backup/id_ed25519
check 'old cron job removed' test ! -e /etc/cron.daily/databases-automysqlbackup
check 'old config removed' test ! -e /etc/automysqlbackup
echo "restrict,command=\"rrsync -wo -no-del /home/offsite/backups\" $(cat /etc/mysql-backup/id_ed25519.pub)" > /home/offsite/.ssh/authorized_keys
chown offsite /home/offsite/.ssh/authorized_keys

b=/var/backup/mysql
mkdir -p /var/backup /run/mysqld && chown mysql /run/mysqld
check 'fails when the server is down' fails_on 2026-01-01
mariadbd-safe >/dev/null 2>&1 &
for _ in $(seq 30); do mariadb-admin --skip-ssl ping >/dev/null 2>&1 && break; sleep 0.5; done
mariadb --skip-ssl -e "CREATE DATABASE one; CREATE TABLE one.t (v TEXT); INSERT INTO one.t VALUES ('café');
  CREATE DATABASE \`two-b\`; CREATE TABLE \`two-b\`.t (i INT); CREATE USER wiki@localhost IDENTIFIED BY 'x'; GRANT SELECT ON one.* TO wiki@localhost;"

# Thursday, so the weekly and monthly copies are only there as first backups.
check 'first run succeeds' on 2026-01-15
cat /tmp/out
check 'daily dumps' has $b/daily 3
check 'system databases are skipped' test ! -e $b/daily/mysql
check 'first weekly copy' has $b/weekly/one 1
check 'first monthly copy' has $b/monthly/one 1
check 'pushed' has /home/offsite/backups/mysql 3
check 'dumps are private' test "$(stat -c %a $b/daily/one/one-2026-01-15.sql.gz)" = 600
check 'grants dumped' bash -c "zcat $b/daily/_grants/*.gz | grep -q 'GRANT SELECT ON .one.'"

mariadb --skip-ssl -e 'DROP DATABASE one; CREATE DATABASE one'
zcat $b/daily/one/one-2026-01-15.sql.gz | mariadb --skip-ssl one
check 'restores' test "$(mariadb --skip-ssl -NBe 'SELECT v FROM one.t')" = café

for day in 16 17 18 19 25; do on 2026-01-$day || { failed=$((failed + 1)); cat /tmp/out; }; done
on 2026-02-01
on 2026-03-01
check 'keeps 3 daily' has $b/daily/one 3
check 'keeps the newest daily' test -f $b/daily/one/one-2026-03-01.sql.gz
check 'keeps 2 weekly' has $b/weekly/one 2
check 'keeps 2 monthly' has $b/monthly/one 2
check 'off-site copies are not pruned' has /home/offsite/backups/mysql/one 8

# A view on a missing table makes mariadb-dump fail part way through.
mariadb --skip-ssl -e 'CREATE TABLE one.gone (i INT); CREATE VIEW one.broken AS SELECT * FROM one.gone; DROP TABLE one.gone'
check 'a failed dump fails the run' fails_on 2026-03-02
check 'a failed dump leaves nothing behind' test ! -e $b/daily/one/one-2026-03-02.sql.gz
check 'a failed dump prunes nothing' has $b/daily/one 3
check 'no partial files' test -z "$(find $b -name '*.partial')"
check 'other databases still dumped' test -f $b/daily/two-b/two-b-2026-03-02.sql.gz
check 'other databases still pushed' test -f /home/offsite/backups/mysql/two-b/two-b-2026-03-02.sql.gz
mariadb --skip-ssl -e 'DROP VIEW one.broken'

push_deleting() {
  mkdir -p /tmp/empty
  rsync -r --delete -e 'ssh -i /etc/mysql-backup/id_ed25519 -o UserKnownHostsFile=/etc/mysql-backup/known_hosts' /tmp/empty/ offsite@localhost:mysql >/dev/null 2>&1
}
refused() { ! "$@"; }
check 'the key cannot delete' refused push_deleting
check 'off-site copies survive a delete' test -f /home/offsite/backups/mysql/one/one-2026-01-15.sql.gz

rm /home/offsite/.ssh/authorized_keys
check 'a failed push fails the run' fails_on 2026-03-03
check 'a failed push keeps the local dump' test -f $b/daily/one/one-2026-03-03.sql.gz

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
