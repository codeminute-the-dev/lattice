// Copyright (c) 2026 The Lattice contributors
// Use of this source code is governed by an ISC
// license that can be found in the LICENSE file.

package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

// fakeNode answers the three calls recentBlocks makes, with a verbosity-2
// getblock shaped like latticed's: full transactions under "rawtx", bare
// txids under "tx".
func fakeNode(t *testing.T) *httptest.Server {
	t.Helper()
	const block = `{
		"hash": "edc17f71", "height": 1, "time": 1797876721, "size": 60072,
		"tx": ["1e3f601e"],
		"rawtx": [{
			"txid": "1e3f601e",
			"vin": [{"coinbase": "51"}],
			"vout": [
				{"value": 2, "n": 0, "scriptPubKey": {"address": "lat1miner"}},
				{"value": 0, "n": 1, "scriptPubKey": {}}
			]
		}]
	}`
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Method string `json:"method"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		var result string
		switch req.Method {
		case "getblockcount":
			result = `1`
		case "getblockhash":
			result = `"edc17f71"`
		case "getblock":
			result = block
		default:
			t.Errorf("unexpected RPC %q", req.Method)
			result = `null`
		}
		_, _ = w.Write([]byte(`{"result":` + result + `,"error":null,"id":"latstatus"}`))
	}))
}

func TestRecentBlocksReadsVerboseTransactions(t *testing.T) {
	srv := fakeNode(t)
	defer srv.Close()
	oldURL := *nodeURL
	*nodeURL = srv.URL
	defer func() { *nodeURL = oldURL }()

	blocks, err := recentBlocks(srv.Client(), 15)
	if err != nil {
		t.Fatal(err)
	}
	// Tip is height 1, so heights 1 and 0 (both answered by the fake).
	if len(blocks) != 2 {
		t.Fatalf("got %d blocks, want 2", len(blocks))
	}
	b := blocks[0]
	if b["miner"] != "lat1miner" {
		t.Errorf("miner = %v, want lat1miner", b["miner"])
	}
	if b["reward"] != 2.0 {
		t.Errorf("reward = %v, want 2", b["reward"])
	}
	if b["txcount"] != 1 {
		t.Errorf("txcount = %v, want 1", b["txcount"])
	}
}
