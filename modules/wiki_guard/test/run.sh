#!/bin/bash
# Test wiki_guard against a real apache in a disposable container.
# Usage: modules/wiki_guard/test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec docker run --rm -v "$PWD":/repo:ro ruby:3.2 bash /repo/modules/wiki_guard/test/inside.sh
