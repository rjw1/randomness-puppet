#!/bin/bash
# Runs inside the container started by run.sh.
set -uo pipefail

mkdir /work
tar -C /repo --exclude=vendor/bundle --exclude=.git --exclude=.bundle -cf - . | tar -C /work -xf -
cd /work || exit 1
(bundle config set path /gems && bundle install --quiet --jobs 4) >/tmp/bundle.log 2>&1 &
(apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server rsync python3 cron) >/tmp/apt.log 2>&1 || cat /tmp/apt.log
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
run() { /usr/local/sbin/file-backup >/tmp/out 2>&1; }
run_fails() { ! run; }
sets() { find "$1" -mindepth 1 -maxdepth 1 -type d | sort; }
has_sets() { [ "$(sets "$1" | wc -l)" = "$2" ]; }
archives() { find "$1" -name '*.tar.gz' | wc -l; }
archived() { grep -qx -- "$2" <<< "$(tar -tzf "$1")"; }
not_archived() { ! archived "$@"; }
restore() { # <set> <pattern> [backup2l options...]
  local set=$1 pattern=$2
  shift 2
  rm -rf /tmp/restore
  mkdir /tmp/restore
  (cd /tmp/restore && BACKUP_DIR=$set backup2l -c /etc/file-backup/config "$@" -r "$pattern") </dev/null >/tmp/restore.log 2>&1
}

ssh-keygen -A >/dev/null
mkdir -p /run/sshd /var/backup /src/.cpanm/work
/usr/sbin/sshd
useradd -m -s /bin/bash offsite
install -d -o offsite /home/offsite/.ssh /home/offsite/backups

cat > /tmp/test.pp <<PP
class { 'mysql_backup':
  remote          => 'offsite@localhost',
  remote_host_key => '$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)',
}
class { 'file_backup':
  sources    => ['/src'],
  remote_dir => 'files',
}
PP
# There is no systemd here, so leave out the timers and the daemon-reloads.
apply() { bundle exec puppet apply --color=false --modulepath=modules:vendor/modules --tags "$1" /tmp/test.pp 2>&1 | grep -E '^Error'; }
apply package,file
apply mysql_backup-ssh-keygen
check 'puppet installed the script' test -x /usr/local/sbin/file-backup
check 'stock cron job removed' test ! -e /etc/cron.daily/zz-backup2l
echo "restrict,command=\"rrsync -wo -no-del /home/offsite/backups\" $(cat /etc/mysql-backup/id_ed25519.pub)" > /home/offsite/.ssh/authorized_keys
chown offsite /home/offsite/.ssh/authorized_keys

b=/var/backup/files
off=/home/offsite/backups/files
echo one > /src/changing
echo same > '/src/with a spáce'
echo junk > /src/.cpanm/work/junk
python3 -c 'import socket; socket.socket(socket.AF_UNIX).bind("/src/sock")'

check 'first run succeeds' run || cat /tmp/out
s1=$(sets $b)
off1="$off/${s1##*/}"
check 'one set' has_sets $b 1
check 'full backup' archived "$s1/all.1.tar.gz" src/changing
check 'skipped files are left out' not_archived "$s1/all.1.tar.gz" src/.cpanm/work/junk
check 'backups are private' test "$(stat -c %a "$s1/all.1.tar.gz")" = 600
check 'pushed' cmp "$s1/all.1.tar.gz" "$off1/all.1.tar.gz"

echo two2 > /src/changing
check 'incremental succeeds' run
check 'incremental has only the change' test "$(tar -tzf "$s1/all.101.tar.gz")" = src/changing

# Stand in for tar to get errors that are hard to cause for real.
# shellcheck disable=SC2016
fake_tar() {
  mkdir -p /tmp/bin
  printf '#!/bin/bash\ncase $1 in czf) %s ;; *) exec /bin/tar "$@" ;; esac\n' "$1" > /tmp/bin/tar
  chmod +x /tmp/bin/tar
}
fake_run() { PATH=/tmp/bin:$PATH run; }
fake_fails() { ! fake_run; }
echo three > /src/changing
fake_tar '/bin/tar "$@"; echo "tar: /src/changing: Read error at byte 0"'
check 'a read error fails the run' fake_fails
check 'the read error is reported' grep -q 'Read error at byte 0' /tmp/out
fake_tar '/bin/tar "$@"; echo "tar: /src/changing: file changed as we read it"'
check 'a file changing during the backup is fine' fake_run
# shellcheck disable=SC2016
fake_tar 'echo cut short > "$2"'
echo four44 > /src/changing
n=$(archives "$s1")
check 'a damaged archive fails the run' fake_fails
check 'the damaged archive is removed' test "$(archives "$s1")" = "$n"
check 'the good ones are not' test -f "$s1/all.1.tar.gz"
check 'and it is not pushed' test "$(archives "$off1")" = "$n"
check 'the next run succeeds' run

restore "$s1" changing
check 'restores the latest version' grep -qx four44 /tmp/restore/src/changing
restore "$s1" changing -t 1
check 'restores an old version' grep -qx one /tmp/restore/src/changing
restore "$off1" src
check 'restores everything from the off-site copy' diff -r --exclude=.cpanm --exclude=sock /src /tmp/restore/src

bad=0
for i in $(seq 200); do
  has_sets $b 1 || break
  echo "run $i" > /src/changing
  # backup2l only compares sizes and whole seconds, and this is quicker than that.
  touch -d "@$((1000000000 + i))" /src/changing
  run || bad=$((bad + 1))
done
s2=$(sets $b | tail -n 1)
check 'every run succeeds' test "$bad" = 0
check 'a new set is started' has_sets $b 2
check 'after 81 archives' test "$(archives "$off1")" = 81
check 'the old set keeps its full backup' test -f "$s1/all.1.tar.gz"
check 'the new set has its own full backup' archived "$s2/all.1.tar.gz" src/changing
restore "$off1" changing
check 'the old set still restores' grep -qx "run $((i - 2))" /tmp/restore/src/changing || { echo "i=$i"; cat /tmp/restore/src/changing; tail -20 /tmp/restore.log; find "$off1" -name '*.list.gz' | sort | tail -4; }

mkdir $b/other
touch "$s2/all.188.list.gz"
sleep 1
run
check 'removes the oldest set' test ! -e "$s1"
check 'keeps the next one' test -f "$s2/all.1.tar.gz"
check 'leaves other directories alone' test -d $b/other
check 'keeps the oldest off-site' test -f "$off1/all.1.tar.gz"

rm /home/offsite/.ssh/authorized_keys
check 'a failed push fails the run' run_fails

sed -i "s/^ROOT_DIR=.*/ROOT_DIR=''/" /etc/file-backup/config
check 'an empty directory setting stops it' run_fails
check 'before deleting anything' test -f "$s2/all.1.tar.gz"

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
