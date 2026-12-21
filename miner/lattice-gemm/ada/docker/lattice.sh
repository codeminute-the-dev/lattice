#!/usr/bin/env bash
# Entry point of the all-in-one Lattice miner image.
#
#   lattice mine           (default) node + Tor + gateway + one miner per GPU
#   lattice wallet         interactive wallet; run with: docker exec -it <name> lattice wallet
#   lattice set-address A  mine to address A (picked up within a minute, or on restart)
#   lattice status         chain height, peers and the mining address
#
# Everything persistent lives in /data (HOME): the chain, the wallet, Tor state
# and the generated RPC credentials.
#
# Environment:
#   LATT_ADDRESS   mining address; otherwise /data/mining-address, set by set-address
#   LATT_GPUS      comma-separated GPU indices as in nvidia-smi (default: all)
#   LATT_MINE_ARGS extra arguments for mine.py (default: --m 4096 --n 4096 --k 2048)
#   LATT_PEERS     extra peers, comma-separated host:port (onion or clearnet)
#   LATT_NO_TOR    set to 1 to skip Tor (then LATT_PEERS must hold a clearnet peer)
set -euo pipefail

SEED_ONION="ghfd3ft7holjedao4w76dvvtdp2v3klm3wso7djcctt2cyz2sdes6zqd.onion:44108"
NODE_DIR=/data/.latticed
WALLET_DIR=/data/.latwallet
CREDS=/data/rpc.env
ADDR_FILE=/data/mining-address
SOCK=/tmp/latticegw.sock

log() { printf '[lattice] %s\n' "$*"; }

creds() {
  if [ ! -s "$CREDS" ]; then
    umask 077
    printf 'RPC_USER=%s\nRPC_PASS=%s\n' \
      "lat_$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n')" \
      "$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')" > "$CREDS"
  fi
  # shellcheck disable=SC1090
  . "$CREDS"
}

write_configs() {
  mkdir -p "$NODE_DIR" "$WALLET_DIR"
  if [ ! -s "$NODE_DIR/latticed.conf" ]; then
    {
      echo "rpcuser=$RPC_USER"
      echo "rpcpass=$RPC_PASS"
      echo "rpclisten=127.0.0.1:44107"
      echo "notls=1"
      echo "listen=0.0.0.0:44108"
      [ "${LATT_NO_TOR:-0}" = 1 ] || { echo "onion=127.0.0.1:9050"; echo "addpeer=$SEED_ONION"; }
    } > "$NODE_DIR/latticed.conf"
  fi
  if [ ! -s "$WALLET_DIR/latwallet.conf" ]; then
    {
      echo "username=$RPC_USER"
      echo "password=$RPC_PASS"
      echo "rpcconnect=127.0.0.1:44107"
      echo "noclienttls=1"
      echo "noservertls=1"
      echo "rpclisten=127.0.0.1:44207"
    } > "$WALLET_DIR/latwallet.conf"
  fi
}

mining_address() {
  if [ -n "${LATT_ADDRESS:-}" ]; then echo "$LATT_ADDRESS"
  elif [ -s "$ADDR_FILE" ]; then cat "$ADDR_FILE"
  fi
}

peer_args() {
  local p out=()
  IFS=',' read -ra ps <<< "${LATT_PEERS:-}"
  for p in "${ps[@]}"; do [ -n "$p" ] && out+=("--addpeer=$p"); done
  echo "${out[@]:-}"
}

gpus() {
  if [ -n "${LATT_GPUS:-}" ]; then tr ',' ' ' <<< "$LATT_GPUS"
  else nvidia-smi --query-gpu=index --format=csv,noheader 2>/dev/null | tr '\n' ' '
  fi
}

rpc() { latctl -u "$RPC_USER" -P "$RPC_PASS" --notls -s 127.0.0.1:44107 "$@"; }

# Ask the node whether an address is a valid Lattice mainnet address. The
# gateway would otherwise reject a typo once a second, forever.
valid_address() { rpc validateaddress "$1" 2>/dev/null | grep -q '"isvalid": true'; }

wait_for_node() {
  until rpc getblockhash 0 >/dev/null 2>&1; do
    kill -0 "$NODE_PID" 2>/dev/null || { log "the node exited during startup"; exit 1; }
    sleep 2 & wait $!
  done
}

# Before the launch time the node refuses to hand out work, and the gateway
# would log an error every second until then. Read the launch time from the
# genesis block and wait for it quietly instead.
wait_for_launch() {
  local hash t left
  hash="$(rpc getblockhash 0)"
  t="$(rpc getblockheader "$hash" 2>/dev/null | sed -n -E 's/^ *"time": *([0-9]+),?$/\1/p')"
  [ -n "$t" ] || return 0
  while left=$(( t - $(date +%s) )); [ "$left" -gt 0 ]; do
    log "Lattice launches $(date -u -d "@$t" '+%-d %b %Y, %H:%M UTC'), in $(( left / 3600 ))h $(( left % 3600 / 60 ))m."
    log "  The node is running and keeps the address set; mining starts by itself at launch."
    sleep $(( left < 3600 ? left + 2 : 3600 )) & wait $!
  done
}

PIDS=()

# docker stop sends SIGTERM to this script only. Pass it on and wait, so the
# node flushes its database instead of being killed mid-write.
stop_all() {
  log "stopping (node flushes its database first)"
  kill -TERM "${PIDS[@]}" 2>/dev/null || true
  wait "${PIDS[@]}" 2>/dev/null || true
  exit 0
}

cmd_mine() {
  creds; write_configs
  trap stop_all TERM INT
  if [ "${LATT_NO_TOR:-0}" != 1 ]; then
    mkdir -p /data/tor && chmod 700 /data/tor
    tor --quiet --SocksPort 127.0.0.1:9050 --DataDirectory /data/tor &
    PIDS+=($!)
  fi
  # shellcheck disable=SC2046
  latticed --configfile="$NODE_DIR/latticed.conf" $(peer_args) &
  NODE_PID=$!
  PIDS+=($NODE_PID)

  wait_for_node
  local addr
  addr="$(mining_address)"
  until [ -n "$addr" ] && valid_address "$addr"; do
    if [ -n "$addr" ]; then
      log "$addr is not a valid Lattice address."
      log "  Fix it:     docker exec <container> lattice set-address lat1...   (or correct LATT_ADDRESS)"
    else
      log "No mining address yet. The node is syncing meanwhile."
      log "  Have one:   docker exec <container> lattice set-address lat1..."
      log "  Need one:   docker exec -it <container> lattice wallet   (Receive, then set-address)"
    fi
    sleep 60 & wait $!   # wait, unlike a foreground sleep, lets a stop signal through
    addr="$(mining_address)"
  done
  wait_for_launch
  log "mining to $addr"

  LATTICED_RPC_URL=http://127.0.0.1:44107 \
  LATTICED_RPC_USER="$RPC_USER" LATTICED_RPC_PASSWORD="$RPC_PASS" \
  LATTICED_MINING_ADDRESS="$addr" MINER_RPC_SOCKET_PATH="$SOCK" \
    lattice-gateway start &
  PIDS+=($!)

  local g list
  list="$(gpus)"
  [ -n "${list// }" ] || { log "no NVIDIA GPU visible: run with --gpus all"; exit 1; }
  for g in $list; do
    # shellcheck disable=SC2086
    (cd /opt/miner && MINER_RPC_SOCKET_PATH="$SOCK" PYTHONPATH=. exec python -u mine.py \
        --device "$g" ${LATT_MINE_ARGS:---m 4096 --n 4096 --k 2048}) &
    PIDS+=($!)
  done
  # If any part dies, stop the rest and let Docker's restart policy start over.
  wait -n "${PIDS[@]}" || true
  log "a component exited; stopping the rest"
  kill -TERM "${PIDS[@]}" 2>/dev/null || true
  wait "${PIDS[@]}" 2>/dev/null || true
  exit 1
}

cmd_wallet() {
  creds; write_configs
  exec latwalletcli --appdata="$WALLET_DIR" --connect=127.0.0.1:44207 \
    --rpcuser="$RPC_USER" --rpcpass="$RPC_PASS" --notls --latwalletbin=/usr/local/bin/latwallet
}

cmd_set_address() {
  local a="${1:-}"
  case "$a" in lat1*) ;; *) echo "usage: lattice set-address lat1..." >&2; exit 2 ;; esac
  creds
  if rpc getblockhash 0 >/dev/null 2>&1 && ! valid_address "$a"; then
    echo "$a is not a valid Lattice address: check for a missing or mistyped character" >&2
    exit 2
  fi
  echo "$a" > "$ADDR_FILE"
  log "mining address set to $a"
  if [ -n "${LATT_ADDRESS:-}" ]; then
    log "LATT_ADDRESS is set and takes precedence: recreate the container without it to use this one"
  elif pgrep -f "lattice-gateway start" >/dev/null; then
    log "already mining to another address: run 'docker restart <container>' to switch"
  else
    log "mining starts within a minute (at launch, if the chain has not started yet)"
  fi
}

cmd_status() {
  creds
  rpc getblockchaininfo || true
  echo "peers: $(rpc getconnectioncount 2>/dev/null || echo '?')"
  echo "mining address: $(mining_address || true)"
}

case "${1:-mine}" in
  mine) cmd_mine ;;
  wallet) cmd_wallet ;;
  set-address) shift; cmd_set_address "$@" ;;
  status) cmd_status ;;
  sh|bash|shell) exec bash ;;
  *) exec "$@" ;;
esac
