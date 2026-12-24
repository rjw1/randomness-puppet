#!/bin/bash
# Test file_backup with backup2l and a real sshd in a disposable container.
# Usage: modules/file_backup/test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec docker run --rm -v "$PWD":/repo:ro ruby:3.2 bash /repo/modules/file_backup/test/inside.sh
