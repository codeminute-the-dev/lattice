// Command gengenesis regenerates node/chaincfg/genesis.go.
//
// It exists so Lattice's genesis blocks are reproducible: anyone can run
//
//	go run ./node/cmd/gengenesis > node/chaincfg/genesis.go
//
// and confirm byte-for-byte that the committed genesis is the one this source
// describes. That is what makes the no-premine claim checkable rather than
// something taken on trust — the coinbase pays 0 to an unspendable OP_RETURN,
// and you can verify it yourself instead of believing a README.
package main

import (
	"flag"
	"fmt"
	"go/format"
	"os"
	"strings"
	"time"

	"github.com/codeminute-the-dev/lattice/node/chaincfg/chainhash"
	"github.com/codeminute-the-dev/lattice/node/wire"
)

// mainLaunch anchors the mainnet genesis. deploy/relaunch/prepare.sh fills it
// in shortly before launch: the Bitcoin block is the newest one at that moment,
// which proves the genesis was not built earlier, and the timestamp is the
// announced launch time. Block 1 must be later than genesis and nodes reject
// blocks more than a few minutes in the future, so nobody, the project
// included, can mine before the announced time.
var mainLaunch = struct {
	btcHeight int
	btcHash   string
	time      int64 // unix seconds, the announced launch time
}{
	btcHeight: 963094,
	btcHash:   "00000000000000000001948df55d30651e4201e27df7cd41d8f1d1e81f2679b1",
	time:      1786518000,
}

// mainStartBits is mainnet's starting difficulty: 400 million tile hashes per
// block, which is one GPU doing 10 million a second (a GTX 1650 does about
// 4.5M/s, an RTX 4060 Ti about 35M/s) hitting the 40-second target. Starting
// at PowLimit instead lets the first miner mint blocks almost for free until
// the difficulty catches up, which is how the first mainnet handed tens of
// thousands of coins to its only miner. Too high a start is the safer error:
// slow blocks loosen the target within hours.
const mainStartBits = 0x1b015798

// testMsg is the genesis coinbase message of every test network.
const testMsg = "Lattice: useful work, fair launch. No premine, no founder allocation. " +
	"Reward 2 LATT, cumulative h/(h+39420000), reset every 3153600 blocks, WTEMA 40s 24h. " +
	"Bitcoin block #963094 is 00000000000000000001948df55d30651e4201e27df7cd41d8f1d1e81f2679b1."

// mainMsg is the mainnet genesis coinbase message. It pins the launch
// parameters into the chain's first block.
func mainMsg() string {
	return fmt.Sprintf("Lattice relaunch: useful work, fair launch. No premine, no founder allocation. "+
		"Reward 2 LATT, cumulative h/(h+39420000), reset every 3153600 blocks, WTEMA 40s 2h. "+
		"Bitcoin block #%d is %s.", mainLaunch.btcHeight, mainLaunch.btcHash)
}

func sigScript(msg string) []byte {
	s := []byte{0x04, 0xff, 0xff, 0x00, 0x1d, 0x01, 0x04}
	b := []byte(msg)
	if len(b) > 255 {
		panic("genesis message too long for OP_PUSHDATA1")
	}
	s = append(s, 0x4c, byte(len(b)))
	return append(s, b...)
}

func coinbase(msg string) *wire.MsgTx {
	return &wire.MsgTx{
		Version: 1,
		TxIn: []*wire.TxIn{{
			PreviousOutPoint: wire.OutPoint{Hash: chainhash.Hash{}, Index: 0xffffffff},
			SignatureScript:  sigScript(msg),
			Sequence:         0xffffffff,
		}},
		TxOut:    []*wire.TxOut{{Value: 0, PkScript: []byte{0x6a}}},
		LockTime: 0,
	}
}

func bytesLit(b []byte, indent string) string {
	var sb strings.Builder
	for i, x := range b {
		if i%8 == 0 {
			sb.WriteString("\n" + indent)
		}
		fmt.Fprintf(&sb, "0x%02x, ", x)
	}
	sb.WriteString("\n")
	return sb.String()
}

func hashLit(name, doc string, h chainhash.Hash) string {
	var sb strings.Builder
	sb.WriteString(doc)
	fmt.Fprintf(&sb, "var %s = chainhash.Hash([chainhash.HashSize]byte{", name)
	sb.WriteString(bytesLit(h[:], "\t"))
	sb.WriteString("})\n\n")
	return sb.String()
}

type net struct {
	label, hashVar, merkleVar, blockVar, coinbaseVar string
	ts                                               int64
	bits                                             uint32
}

// coinbaseLit renders a genesis coinbase transaction as Go source.
func coinbaseLit(name, doc, msg string) string {
	return doc + `var ` + name + ` = wire.MsgTx{
	Version: 1,
	TxIn: []*wire.TxIn{
		{
			PreviousOutPoint: wire.OutPoint{
				Hash:  chainhash.Hash{},
				Index: 0xffffffff,
			},
			// ` + msg + `
			SignatureScript: []byte{` + bytesLit(sigScript(msg), "\t\t\t\t") + `			},
			Sequence: 0xffffffff,
		},
	},
	TxOut: []*wire.TxOut{
		{
			Value: 0x0,
			PkScript: []byte{
				0x6a, /* OP_RETURN — unspendable */
			},
		},
	},
	LockTime: 0,
}

`
}

func main() {
	info := flag.Bool("info", false, "print the mainnet genesis hash and coinbase message instead of Go source")
	flag.Parse()
	if *info {
		hdr := wire.BlockHeader{
			Version:    1,
			MerkleRoot: coinbase(mainMsg()).TxHash(),
			Timestamp:  time.Unix(mainLaunch.time, 0),
			Bits:       mainStartBits,
		}
		fmt.Printf("%s\n%s\n", hdr.BlockHash(), mainMsg())
		return
	}

	testMerkle := coinbase(testMsg).TxHash()
	mainMerkle := coinbase(mainMsg()).TxHash()

	nets := []net{
		// Mainnet starts at mainStartBits. Every test network's genesis
		// carries its PowLimitBits, so its first block satisfies the same
		// difficulty floor the chain enforces from then on.
		{"main", "genesisHash", "genesisMerkleRoot", "genesisBlock", "mainGenesisCoinbaseTx", mainLaunch.time, mainStartBits},
		{"regression test", "regTestGenesisHash", "regTestGenesisMerkleRoot", "regTestGenesisBlock", "genesisCoinbaseTx", 1786258800, 0x1e010000},
		{"test", "testNetGenesisHash", "testNetGenesisMerkleRoot", "testNetGenesisBlock", "genesisCoinbaseTx", 1786431600, 0x1e010000},
		{"test2", "testNet2GenesisHash", "testNet2GenesisMerkleRoot", "testNet2GenesisBlock", "genesisCoinbaseTx", 1786345200, 0x1e010000},
		{"simulation test", "simNetGenesisHash", "simNetGenesisMerkleRoot", "simNetGenesisBlock", "genesisCoinbaseTx", 1786172400, 0x207fffff},
		{"signet test", "sigNetGenesisHash", "sigNetGenesisMerkleRoot", "sigNetGenesisBlock", "genesisCoinbaseTx", 1786086000, 0x1d0fffff},
	}

	var out strings.Builder
	out.WriteString(`// Copyright (c) 2026 The Lattice contributors
// Use of this source code is governed by an ISC
// license that can be found in the LICENSE file.

// Code generated by node/cmd/gengenesis. DO NOT EDIT.
//
// Regenerate with:
//
//	go run ./node/cmd/gengenesis > node/chaincfg/genesis.go
//
// TestGenesisIsReproducible in genesis_test.go re-derives every hash below and
// fails if a literal here has drifted from the block it claims to describe.

package chaincfg

import (
	"time"

	"github.com/codeminute-the-dev/lattice/node/chaincfg/chainhash"
	"github.com/codeminute-the-dev/lattice/node/wire"
)

`)
	const unspendable = "// Its single output pays a value of 0 to a bare OP_RETURN, which is provably\n" +
		"// unspendable. No address, no allocation, no founder reward: the chain begins\n" +
		"// with zero coins in existence and every LATT that will ever exist is mined\n" +
		"// after this block.\n"
	out.WriteString(coinbaseLit("mainGenesisCoinbaseTx",
		"// mainGenesisCoinbaseTx is the coinbase transaction of the mainnet genesis\n"+
			"// block. Its message anchors the launch to a recent Bitcoin block.\n//\n"+unspendable,
		mainMsg()))
	out.WriteString(coinbaseLit("genesisCoinbaseTx",
		"// genesisCoinbaseTx is the coinbase transaction for the genesis blocks of\n"+
			"// every test network.\n//\n"+unspendable,
		testMsg))

	out.WriteString(hashLit("genesisMerkleRoot",
		"// genesisMerkleRoot is the hash of mainGenesisCoinbaseTx.\n", mainMerkle))
	out.WriteString(hashLit("testGenesisMerkleRoot",
		"// testGenesisMerkleRoot is the hash of genesisCoinbaseTx, shared by every\n"+
			"// test network.\n", testMerkle))

	for i, n := range nets {
		merkle := testMerkle
		if i == 0 {
			merkle = mainMerkle
		}
		hdr := wire.BlockHeader{
			Version:    1,
			PrevBlock:  chainhash.Hash{},
			MerkleRoot: merkle,
			Timestamp:  time.Unix(n.ts, 0),
			Bits:       n.bits,
		}
		h := hdr.BlockHash()

		out.WriteString(hashLit(n.hashVar,
			fmt.Sprintf("// %s is the hash of the first block in the block chain for the\n// %s network (genesis block).\n", n.hashVar, n.label), h))

		if i > 0 {
			fmt.Fprintf(&out, "// %s is the merkle root of the %s network genesis\n// block. Every test network shares the same coinbase.\nvar %s = testGenesisMerkleRoot\n\n",
				n.merkleVar, n.label, n.merkleVar)
		}

		fmt.Fprintf(&out, `// %s defines the genesis block of the block chain which serves
// as the public transaction ledger for the %s network.
var %s = wire.MsgBlock{
	MsgHeader: wire.MsgHeader{
		MsgCertificate: wire.MsgCertificate{
			Certificate: &wire.CertificateV1{
				Hash:      %s,
				ProofData: []byte{0xde, 0xad, 0xbe, 0xef}, // Vanity proof for genesis block
			},
		},
		BlockHeader: wire.BlockHeader{
			Version:    1,
			PrevBlock:  chainhash.Hash{},
			MerkleRoot: %s,
			Timestamp:  time.Unix(%d, 0), // %s
			Bits:       %#08x,
		},
	},
	Transactions: []*wire.MsgTx{&%s},
}

`, n.blockVar, n.label, n.blockVar, n.hashVar, n.merkleVar, n.ts,
			time.Unix(n.ts, 0).UTC().Format("2006-01-02 15:04:05 MST"), n.bits, n.coinbaseVar)
	}

	src, err := format.Source([]byte(out.String()))
	if err != nil {
		panic(err)
	}
	os.Stdout.Write(src)
}
