#!/bin/bash
# Test mysql_backup against a real MariaDB and sshd in a disposable container.
# Usage: modules/mysql_backup/test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec docker run --rm -v "$PWD":/repo:ro ruby:3.2 bash /repo/modules/mysql_backup/test/inside.sh
