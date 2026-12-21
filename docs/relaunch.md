# Mainnet relaunch

**Launch: Saturday 2 January 2027, 18:00 UTC.** The genesis on the `relaunch`
branch is a placeholder until a few hours before then, when the Bitcoin anchor
is taken and the launch time is written in (step 2 of the runbook below). The
genesis hash and anchor are published with the release.

The first Lattice mainnet ran from August to October 2026 with a single
operator. It started at the minimum difficulty, which rises by at most about
0.05% per block, so its only miner minted tens of thousands of nearly free
blocks before anyone else could have joined. A chain where one party holds all
of the supply is not a fair launch, whatever the genesis block says.

So mainnet starts again, from a new genesis block, with everyone at zero. The
first chain is abandoned: its coins are not carried over, have no claim on the
new chain, and nodes on the two chains cannot talk to each other.

## What changes

| | First mainnet | Relaunch |
|---|---|---|
| Genesis | anchored to Bitcoin block #963094 | anchored to a Bitcoin block mined hours before launch |
| Genesis timestamp | before any mining | the announced launch time; no block can be dated earlier |
| Starting difficulty | the floor (`PowLimit`) | about 400 million tile hashes per block, one mid-range GPU |
| Difficulty half-life | 24 hours | 2 hours |
| Certificate version | V3, V4 from height 394,200 | V4 from block 1 |
| Network magic | `LATM` | `LATN` |

Emission, block time, ports, address format and every other rule are
unchanged.

Why each one:

- **Launch-time genesis.** Block 1 must be later than the genesis timestamp and
  nodes reject blocks dated more than a few minutes in the future. Nobody, the
  project included, can mine before the announced time.
- **Bitcoin anchor.** The genesis embeds the hash of a Bitcoin block that did
  not exist until shortly before launch, so it cannot have been prepared and
  mined in private earlier.
- **Starting difficulty.** Tens of millions of times above the floor. If launch
  hashrate is lower than one mid-range GPU, the first blocks are slow and the
  target loosens within hours. If it is higher, the 2-hour half-life catches up
  within a few hundred blocks instead of tens of thousands.
- **V4 from block 1.** Proofs carry Lattice-specific salts, so hardware mining
  Pearl cannot point its existing work at Lattice. The first mainnet waited for
  a native miner; the relaunch ships with one ([GPU mining](gpu-mining.md)).
- **New magic.** Old nodes disconnect immediately instead of trying to sync a
  chain they cannot validate.

## Check it yourself

```bash
go run ./node/cmd/gengenesis | diff - node/chaincfg/genesis.go && echo "genesis reproduces"
go run ./node/cmd/gengenesis -info      # genesis hash and coinbase message
go test -tags xmss,zkpow ./node/chaincfg/ -run 'Genesis|Mainnet' -v
```

Then look the Bitcoin block from the coinbase message up on any explorer and
compare its time with the launch announcement.

## Launch runbook (operator)

1. **Announce the date** at least a week ahead: site, release notes, and the
   announcement thread. Link this page and the `relaunch` branch so the
   parameters can be reviewed before they are final.
2. **A few hours before launch**, on a machine with Go and the built libraries:

   ```bash
   git switch relaunch
   deploy/relaunch/prepare.sh "2026-11-01 18:00 UTC"
   git commit -am "Mainnet relaunch genesis"
   git switch main && git merge --ff-only relaunch && git push
   gh workflow run "Blockchain / Release" --ref main
   ```

   Publish the draft release once the workflow is green, and post the genesis
   hash and Bitcoin anchor that `prepare.sh` printed.

   Timing: the push starts `Blockchain / Build` (about 20 minutes), the
   release workflow needs it, and publishing the release starts the miner
   image build (about 20 minutes more) that gives `lattice-miner:latest`.
   Start this step at least two hours before launch. The release is
   `v0.2.0-alpha` (`version/version.go`); `v0.1.0-alpha` is the first
   mainnet's, so mark that one as superseded in its notes.
3. **Switch the project's own services over.** `task build:blockchain
   build:latstatus` (install `task` first if needed:
   `go install github.com/go-task/task/v3/cmd/task@v3.46.4`), then
   `deploy/relaunch/switch-services.sh` does the rest of this step except the
   wallet. By hand: stop the node, peer, wallet,
   status page, gateway and miner. Move the old data aside rather than deleting
   it (`~/.latticed/data`, `~/.latticed-peer/data`, `~/.latwallet/mainnet`),
   install the new binaries, create a new wallet and write down its seed, and
   start everything again. Before the launch time the node logs
   `block timestamp ... is too far in the future` when asked for a template;
   that is expected and mining starts on its own at launch.
4. **After launch**, check block 1 against the published genesis hash, and
   update the site's status note.

The Tor seed (`deploy/seed/tor-seed.sh`) needs no change: the hidden service
points at the P2P port, and whatever node listens there is on the new chain.
