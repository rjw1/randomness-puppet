#!/bin/bash
# Dump every database, rotate the copies and push them off-site.
# Managed by puppet (mysql_backup). Settings are in /etc/mysql-backup/config.
set -uo pipefail
umask 077

etc=/etc/mysql-backup
# shellcheck source=/dev/null
. "$etc/config" || exit 1

# The 11.4+ clients insist on TLS, which the server does not offer. This only
# ever connects over the local socket.
mysql_opts=(--skip-ssl)
today=$(date +%F)
failed=0

fail() {
  echo "ERROR: $*" >&2
  failed=1
}

# prune <directory> <copies to keep>. The names sort by date.
prune() {
  find "$1" -maxdepth 1 -type f -name '*.sql.gz' | sort -r | tail -n +"$(($2 + 1))" | xargs -r -d '\n' rm -f --
}

# keep <period> <name> <copies to keep> <file name>
keep() {
  local dir="$BACKUP_DIR/$1/$2"
  mkdir -p "$dir" && ln -f "$BACKUP_DIR/daily/$2/$4" "$dir/$4" && prune "$dir" "$3"
}

# backup <name> <mariadb-dump options...>
backup() {
  local name=$1 dir="$BACKUP_DIR/daily/$1" file="$1-$today.sql.gz" tmp
  shift
  tmp="$BACKUP_DIR/.$name.partial"
  mkdir -p "$dir" || return 1
  if ! mariadb-dump "${mysql_opts[@]}" "$@" | gzip > "$tmp" ||
    [[ "$(zcat "$tmp" | tail -n 1)" != '-- Dump completed'* ]]; then
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$dir/$file" && prune "$dir" "$KEEP_DAILY" || return 1

  if [ "$(date +%u)" = 7 ] || [ ! -d "$BACKUP_DIR/weekly/$name" ]; then
    keep weekly "$name" "$KEEP_WEEKLY" "$file" || return 1
  fi
  if [ "$(date +%d)" = 01 ] || [ ! -d "$BACKUP_DIR/monthly/$name" ]; then
    keep monthly "$name" "$KEEP_MONTHLY" "$file" || return 1
  fi
  echo "$name: $(stat -c %s "$dir/$file") bytes"
}

mkdir -p "$BACKUP_DIR" || exit 1

if ! databases=$(mariadb "${mysql_opts[@]}" -NBe 'SHOW DATABASES'); then
  echo "ERROR: could not list the databases" >&2
  exit 1
fi

while read -r db; do
  [[ " $EXCLUDE " = *" $db "* ]] && continue
  backup "$db" --single-transaction --routines --triggers --events -- "$db" </dev/null ||
    fail "backing up $db failed"
done <<< "$databases"

backup _grants --system=users || fail "backing up the grants failed"

if [ -n "$REMOTE" ]; then
  rsync -rt --ignore-existing --chmod=D700,F600 --timeout=300 \
    -e "ssh -i $etc/id_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=30 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$etc/known_hosts" \
    "$BACKUP_DIR/daily/" "$REMOTE:$REMOTE_DIR" ||
    fail "pushing to $REMOTE failed"
fi

exit "$failed"
