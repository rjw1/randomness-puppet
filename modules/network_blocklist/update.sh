#!/bin/bash
# Regenerate the list of networks announced by an AS.
#
# Usage: ./update.sh <name> <asn>
#   e.g. ./update.sh tencent 132203
set -euo pipefail

name=$1
asn=$2
out="$(dirname "$0")/files/${name}.txt"

curl -sSf --max-time 60 "https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS${asn}" |
  python3 -c '
import ipaddress, json, sys
nets = [ipaddress.ip_network(p["prefix"]) for p in json.load(sys.stdin)["data"]["prefixes"]]
if not nets:
    sys.exit("no prefixes returned")
for version in (4, 6):
    for net in ipaddress.collapse_addresses(n for n in nets if n.version == version):
        print(net)
' > "${out}.tmp"
mv "${out}.tmp" "$out"
wc -l "$out"
