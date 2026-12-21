#!/usr/bin/env bash
# Move the project's own services from the first mainnet to the relaunched one
# (step 3 of docs/relaunch.md). Run it after prepare.sh, the genesis commit and
# `task build:blockchain`, so bin/ holds binaries with the new genesis.
#
#   deploy/relaunch/switch-services.sh
#
# Old chain and wallet data are moved aside with a timestamp, never deleted.
# The wallet daemon is left stopped: the first-mainnet wallet database does not
# belong to the new chain. Create or restore a wallet with latwalletcli, then
# start latwallet and latwalletgui again.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ts="$(date +%s)"
units_stop=(lattice-miner@0 lattice-gateway latwalletgui latwallet latstatus latticed-peer latticed)
units_start=(latticed latticed-peer latstatus lattice-gateway lattice-miner@0)

[ -x "$REPO/bin/latticed" ] || { echo "build bin/latticed first (task build:blockchain)" >&2; exit 1; }
# prepare.sh writes the launch time into gengenesis; the placeholder is in the past.
launch="$(sed -n -E 's/^\s*time:\s*([0-9]+),.*/\1/p' "$REPO/node/cmd/gengenesis/main.go" | head -1)"
if [ -z "$launch" ] || [ "$launch" -lt "$(( $(date +%s) - 86400 ))" ]; then
  echo "the genesis still has the placeholder launch time: run deploy/relaunch/prepare.sh first" >&2; exit 1
fi

echo "stopping: ${units_stop[*]}"
systemctl --user stop "${units_stop[@]}"

move_aside() { if [ -e "$1" ]; then mv "$1" "$1.first-mainnet-$ts"; echo "moved $1 -> $1.first-mainnet-$ts"; fi; }
move_aside "$HOME/.latticed/data"
move_aside "$HOME/.latticed-peer/data"
move_aside "$HOME/.latwallet/mainnet"

# The node's built-in CPU miner is pointless at the relaunch's starting
# difficulty; the GPU miner does the work.
conf="$HOME/.latticed/latticed.conf"
cp "$conf" "$conf.bak-$ts"
sed -i -E 's/^generate=1$/; generate=1 (off since the relaunch: CPU mining is pointless at its difficulty)/' "$conf"

echo "starting: ${units_start[*]}"
systemctl --user start "${units_start[@]}"
sleep 5
systemctl --user --no-pager --lines=0 status "${units_start[@]}" | grep -E '^\S|Active:'
echo
echo "Before the launch time the node logs 'block timestamp ... is too far in the future'"
echo "when asked for a template. That is expected; mining starts at launch."
