#!/bin/bash
# Test holding_page against a real apache in a disposable container.
# Usage: modules/holding_page/test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec docker run --rm --sysctl net.ipv6.conf.all.disable_ipv6=0 -v "$PWD":/repo:ro ruby:3.2 bash /repo/modules/holding_page/test/inside.sh
