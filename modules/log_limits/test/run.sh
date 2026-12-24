#!/bin/bash
# Test log_limits against the real logrotate in a disposable container.
# Usage: modules/log_limits/test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec docker run --rm -v "$PWD":/repo:ro ruby:3.2 bash /repo/modules/log_limits/test/inside.sh
