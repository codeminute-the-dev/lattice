# Mining with Docker

One container runs everything a solo miner needs: a full node, Tor (to reach the
network's seed), the mining gateway, one GPU miner per card, and a wallet. Nothing
to compile.

## You need

- An NVIDIA GPU from Turing (RTX 20, GTX 16) up, driver 570 or newer. For
  Pascal (GTX 10) or an older driver, use the `cu126` tag below.
- Linux with Docker and the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html).
  Docker Desktop on Windows 11 with WSL 2 also passes GPUs through; I have not
  tested it there yet, so please report how it goes.
- Under 1 GB of free GPU memory per card, and about 12 GB of disk for the image.
- A reasonable CPU. Each block you find needs a zero-knowledge proof built on the
  CPU before it can be published: about 9 seconds on a 6-core Ryzen 5 7600X,
  22 seconds when limited to 2 of its cores. Blocks come every 40 seconds, so on
  a slow 2-core mining-rig CPU some of your blocks can lose the race to a
  faster miner's.

## Start

```bash
docker run -d --name lattice --gpus all --restart unless-stopped \
  -v lattice:/data ghcr.io/codeminute-the-dev/lattice/lattice-miner:latest
docker logs -f lattice
```

The node starts syncing right away. Mining waits until you give it an address.

Starting before the launch time is fine, and a good way to be ready: the
container says when the chain starts, then waits quietly and begins mining by
itself at that moment.

## Get an address and mine to it

```bash
docker exec -it lattice lattice wallet
```

Create a wallet, **write down the seed words** (they are the only backup), then
choose Receive and copy the `lat1...` address. Then:

```bash
docker exec lattice lattice set-address lat1...
```

Mining starts within a minute. Already have an address from another wallet?
Skip the wallet step, or pass it at start with `-e LATT_ADDRESS=lat1...`.

## Check on it

```bash
docker exec lattice lattice status    # height, peers, mining address
docker logs --tail 50 lattice         # miner lines show tile hashes/s and blocks found
```

## Options

| Variable | Default | |
|---|---|---|
| `LATT_ADDRESS` | | mining address (overrides `set-address`) |
| `LATT_GPUS` | all | GPU indices as in `nvidia-smi`, e.g. `0,2` |
| `LATT_MINE_ARGS` | `--m 4096 --n 4096 --k 2048` | matrix shape per attempt; smaller uses less GPU memory |
| `LATT_PEERS` | | extra peers, comma-separated `host:port` |
| `LATT_NO_TOR` | `0` | `1` skips Tor; then `LATT_PEERS` must hold a clearnet peer |

Add `-p 44108:44108` if your machine can accept inbound connections: your node
then helps other people join the network.

## Older cards

```bash
docker run -d --name lattice --gpus all --restart unless-stopped \
  -v lattice:/data ghcr.io/codeminute-the-dev/lattice/lattice-miner:cu126
```

## What is in the volume

`lattice:/data` holds the chain, the wallet, Tor state and generated RPC
passwords. Deleting the volume deletes the wallet: keep the seed words.

## Building the image yourself

```bash
docker build -f miner/lattice-gemm/ada/docker/Dockerfile -t lattice-miner .
docker build -f miner/lattice-gemm/ada/docker/Dockerfile --build-arg TORCH_INDEX=cu126 -t lattice-miner:cu126 .
```
