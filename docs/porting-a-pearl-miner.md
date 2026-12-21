# Porting a Pearl miner or pool to Lattice

For authors of third-party Pearl miners (int8 NoisyGEMM) and Pearl pool operators.

Lattice is a fork of Pearl. Its proof of work is Pearl's pre-FP8 mainnet work
function (MoE, dense-only, rank-penalty and salted-seed rules all active) with
one change: the two constants that salt the matrix commitments. If your kernel
mines Pearl today on RTX 20/30/40/50, AMD or Intel cards, it can mine Lattice
after you change those constants and a few chain parameters.

Pearl's proposed FP8 fork (PIP-3, still a draft with no mainnet height when
this was written) limits Pearl mining to Hopper and Blackwell. Lattice has no
plan to follow it: the int8 work function stays.

## What is different from Pearl mainnet

| | Pearl mainnet (int8, V3) | Lattice mainnet |
|---|---|---|
| Certificate version | 3 | 4, from block 1 |
| Seed salt A | `blake3("pearl/cert-v3/noise-seed/A")` | `blake3("lattice/cert-v4/noise-seed/A")` |
| Seed salt B | `blake3("pearl/cert-v3/noise-seed/B")` | `blake3("lattice/cert-v4/noise-seed/B")` |
| Block time | Pearl's | 40 seconds |
| Difficulty | Pearl's | WTEMA, 2-hour half-life |
| Network magic | Pearl's | `LATN` (`0x4C41544E`) |
| P2P / RPC ports | Pearl's | 44108 / 44107 |
| Address prefix | Pearl's | `lat1...` |

**Do not confuse the version numbers.** Lattice's certificate version 4 is the
int8 work function with Lattice salts. Pearl's FP8 fork also calls its new
certificate version 4. They are unrelated. Select the code path by chain, then
by the template's `requiredcertversion`, never by the version number alone.

Everything else (bind message, seed chain, MoE routing fold, circuits, wire
layout, share format) is unchanged. The V4 wire layout is
`Version(4) | HeaderHash(32) | PublicDataLen(4) | PublicData(N) | ProofDataLen(4) | ProofData`,
and the header's proof commitment is `double_sha256(cert_version_le32 + public_data)`.

## The change in your miner

In the bind step, key the BLAKE3 hash with the Lattice salts:

```text
bound_a = blake3(hash_a || m_le32 || 0^28, key = blake3("lattice/cert-v4/noise-seed/A"))
bound_b = blake3(hash_b || n_le32 || 0^28, key = blake3("lattice/cert-v4/noise-seed/B"))
```

For MoE jobs, salt before the routing fold, exactly as Pearl V3 does
([salted-seed-fork-upgrade-guide.md](salted-seed-fork-upgrade-guide.md)).

## Check your port

- Rust: `zk-pow/src/api/seed.rs` holds the salts and pinned commitment-hash
  vectors for both the Pearl and Lattice domains
  (`commitment_hash_pinned_vectors`, `commitment_hash_pinned_vector_salted_moe`).
- Python: `miner/miner-base/src/miner_base/commitment_hash.py`
  (`LATTICE_SEED_SALT_A`, `LATTICE_SEED_SALT_B`).
- End to end: `miner/lattice-gemm/ada/test_end_to_end.py` mines V4 blocks on a
  GPU and checks them with the node's Rust verifier. It also checks that a
  proof built with Pearl's salts is rejected under Lattice rules, and the
  reverse.

A working open-source miner for NVIDIA Pascal and newer is in
[`miner/lattice-gemm/ada/`](../miner/lattice-gemm/ada/) (see
[gpu-mining.md](gpu-mining.md)). Its CUDA kernels are a reference for the
salted derivation.

## Pools

`getblocktemplate` reports `requiredcertversion: 4`. Verify shares with
`verify_plain_proof_for_cert_version(4, ...)` from `py-lattice-mining`, or the
C FFI `verify_zk_proof_v4_with_nbits`. A share mined with Pearl's salts fails
verification on Lattice and the reverse, so a Pearl share can never be
credited as a Lattice share by mistake.

Lattice is designed for solo mining (40-second blocks keep payouts frequent),
but pools are welcome. Open an issue on GitHub if anything here is unclear or
wrong.
