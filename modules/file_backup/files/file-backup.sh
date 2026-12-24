#!/bin/bash
# Run backup2l, check what it made and push it off-site.
# Managed by puppet (file_backup). Settings are in /etc/file-backup/config.
set -uo pipefail
umask 077
export LC_ALL=C

config=/etc/file-backup/config
key_dir=/etc/mysql-backup
# shellcheck source=/dev/null
. "$config" || exit 1
: "${ROOT_DIR:?}" "${KEEP_FULL:?}" "${MAX_PER_LEVEL:?}"
failed=0

fail() {
  echo "ERROR: $*" >&2
  failed=1
}

sets() { find "${ROOT_DIR:?}" -mindepth 1 -maxdepth 1 -type d -name '20[0-9][0-9]-*' | sort -r; }
last_archive() { find "${1:?}" -name 'all.*.list.gz' -printf '%f\n' | sort -r | head -n 1 | sed 's/\.list\.gz$//'; }

# Print the errors backup2l recorded, apart from those caused by files changing
# or disappearing during the backup.
errors() {
  local line
  zcat "$1.error.gz" | while IFS= read -r line; do
    case $line in
      *': file changed as we read it' | *': File removed before we read it' | \
        *': Cannot stat: No such file or directory' | \
        'tar: Exiting with failure status due to previous errors') ;;
      '< '*) [ ! -e "${line#< }" ] || echo "not in the archive: ${line#< }" ;;
      [0-9]*[acd][0-9]* | ---) ;;
      *) echo "$line" ;;
    esac
  done
}

mkdir -p "$ROOT_DIR" || exit 1

set_dir=$(sets | head -n 1)
# backup2l would delete the full backup to make room for the next one, so start
# a new set once this one has every archive it can hold.
if [ -z "$set_dir" ] || [ -e "$set_dir/all.1$MAX_PER_LEVEL$MAX_PER_LEVEL.list.gz" ]; then
  set_dir="$ROOT_DIR/$(date +%F-%H%M%S)"
  mkdir "$set_dir" || exit 1
fi

before=$(last_archive "$set_dir")
BACKUP_DIR=$set_dir backup2l -c "$config" -b || fail "backup2l failed"
archive=$(last_archive "$set_dir")

if [ "$archive" = "$before" ]; then
  fail "backup2l did not make a new archive"
elif ! gzip -t "$set_dir/$archive".{list,tar,error}.gz || ! tar -tzf "$set_dir/$archive.tar.gz" >/dev/null; then
  # The next backup would be based on this one, so it can't stay.
  fail "$archive is damaged, removing it"
  rm -f "${set_dir:?}/${archive:?}".*
else
  problems=$(errors "$set_dir/$archive")
  [ -z "$problems" ] || fail "$archive is missing some files:"$'\n'"$problems"
  sets | tail -n +"$((KEEP_FULL + 1))" | xargs -r -d '\n' rm -rf --
fi
rm -f "${set_dir:?}"/TMP.*
# With nothing in it, there is nothing to base the next backup on.
[ -n "$(last_archive "$set_dir")" ] || rm -rf "${set_dir:?}"

if [ -n "$REMOTE" ]; then
  rsync -rtL --ignore-existing --chmod=D700,F600 --timeout=300 \
    -e "ssh -i $key_dir/id_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=30 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$key_dir/known_hosts" \
    "$ROOT_DIR/" "$REMOTE" ||
    fail "pushing to $REMOTE failed"
fi

exit "$failed"
