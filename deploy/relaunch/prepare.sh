#!/usr/bin/env bash
# Anchor the mainnet genesis for launch.
#
#   deploy/relaunch/prepare.sh "2026-11-01 18:00 UTC"
#
# Run this shortly before the announced launch (a few hours ahead leaves time
# to build and publish the release). It:
#
#   1. takes the Bitcoin block one below the current tip, asking three
#      independent explorers and refusing to continue unless two agree,
#   2. writes that block and the launch time into node/cmd/gengenesis,
#   3. regenerates node/chaincfg/genesis.go and runs the chaincfg tests,
#   4. prints the new genesis hash and coinbase message.
#
# Needs Go, python3, and the zkpow and xmss libraries built (see README).
#
# It does not commit, tag or publish anything. Review the diff, then follow
# docs/relaunch.md.
#
# The Bitcoin hash proves the genesis was built after that block. The
# timestamp makes the launch time binding: block 1 must be later than genesis,
# and nodes reject blocks dated more than a few minutes ahead of their clock.
set -euo pipefail

[ $# -eq 1 ] || { sed -n 2,20p "$0"; exit 1; }
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GEN="$REPO/node/cmd/gengenesis/main.go"

launch="$(date -u -d "$1" +%s)" || { echo "cannot parse launch time: $1" >&2; exit 1; }
now="$(date -u +%s)"
if [ "$launch" -le "$((now + 600))" ]; then
  echo "launch time must be at least 10 minutes in the future" >&2
  exit 1
fi

# Ask three independent explorers and require at least two to agree, so one
# that is down, blocked or lying cannot pick the anchor.
read -r height hash_a < <(python3 - <<'PY'
import json, sys, urllib.request
def get(url):
    with urllib.request.urlopen(url, timeout=20) as r:
        return r.read().decode().strip()
sources = {
    "blockstream.info": (lambda: int(get("https://blockstream.info/api/blocks/tip/height")),
                         lambda h: get(f"https://blockstream.info/api/block-height/{h}")),
    "mempool.space":    (lambda: int(get("https://mempool.space/api/blocks/tip/height")),
                         lambda h: get(f"https://mempool.space/api/block-height/{h}")),
    "blockcypher.com":  (lambda: json.loads(get("https://api.blockcypher.com/v1/btc/main"))["height"],
                         lambda h: json.loads(get(f"https://api.blockcypher.com/v1/btc/main/blocks/{h}?limit=1"))["hash"]),
}
tips = {}
for name, (tip, _) in sources.items():
    try:
        tips[name] = tip()
    except Exception as e:
        print(f"{name}: {e}", file=sys.stderr)
if len(tips) < 2:
    sys.exit("fewer than two Bitcoin explorers answered")
# Explorers can be a block apart; take one below the lowest tip so every
# source has it and it already has a confirmation on top.
height = min(tips.values()) - 1
hashes = {}
for name in tips:
    try:
        hashes[name] = sources[name][1](height).lower()
    except Exception as e:
        print(f"{name}: {e}", file=sys.stderr)
for h in set(hashes.values()):
    agree = [n for n, v in hashes.items() if v == h]
    if len(agree) >= 2 and len(h) == 64 and h.startswith("00000000"):
        print(f"Bitcoin block {height} {h}: agreed by {', '.join(agree)}", file=sys.stderr)
        print(height, h)
        sys.exit(0)
sys.exit(f"explorers do not agree on Bitcoin block {height}: {hashes}")
PY
)
[ -n "${hash_a:-}" ] || exit 1

python3 - "$GEN" "$height" "$hash_a" "$launch" <<'PY'
import re, sys
path, height, h, ts = sys.argv[1:]
src = open(path).read()
new, n = re.subn(
    r'(var mainLaunch = struct \{.*?\}\{\n)\tbtcHeight: \d+,\n\tbtcHash:   "[0-9a-f]+",\n\ttime:      \d+,\n',
    lambda m: f'{m.group(1)}\tbtcHeight: {height},\n\tbtcHash:   "{h}",\n\ttime:      {ts},\n',
    src, flags=re.S)
if n != 1:
    sys.exit("could not find mainLaunch in " + path)
open(path, "w").write(new)
PY

cd "$REPO"
go run ./node/cmd/gengenesis > node/chaincfg/genesis.go
go test -tags xmss,zkpow ./node/chaincfg/ >/dev/null

cat <<EOF

Bitcoin anchor: block $height $hash_a
Launch time:    $(date -u -d "@$launch" '+%Y-%m-%d %H:%M:%S UTC') ($launch)
Genesis hash and message:
$(go run ./node/cmd/gengenesis -info)

Next: review 'git diff', commit, then follow docs/relaunch.md.
EOF
