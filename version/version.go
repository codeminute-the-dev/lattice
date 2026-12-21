// Copyright (c) 2025-2026 The Pearl Research Labs
// Use of this source code is governed by an ISC
// license that can be found in the LICENSE file.

// Package version provides the canonical version for all Lattice binaries.
// All components in the monorepo delegate to this package so the version
// is defined in a single place.
package version

import (
	"bytes"
	"fmt"
	"strings"
)

const semanticAlphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-"

// These constants define the application version and follow the semantic
// versioning 2.0.0 spec (http://semver.org/).
const (
	// Lattice's version numbering starts fresh at 0.1.0 rather than
	// continuing Pearl's. The codebase is inherited, but the chain,
	// its genesis, and its consensus parameters are not, so carrying
	// Pearl's version forward would imply a compatibility that does
	// not exist.
	//
	// 0.2.0 is the mainnet relaunch (docs/relaunch.md). Releases up to
	// 0.1.x belong to the abandoned first mainnet.
	Major uint = 0
	Minor uint = 2
	Patch uint = 0

	// PreRelease MUST only contain characters from semanticAlphabet
	// per the semantic versioning spec.
	PreRelease = "alpha"
)

// Build may be overridden at link time via
// -ldflags "-X github.com/codeminute-the-dev/lattice/version.Build=<value>".
var Build string

// Version returns the application version as a properly formed string per the
// semantic versioning 2.0.0 spec (http://semver.org/).
func Version() string {
	v := UserAgent()

	if build := normalizeVerString(Build); build != "" {
		v = fmt.Sprintf("%s+%s", v, build)
	}

	return v
}

// UserAgent returns the version string to advertise in p2p user agents:
// "major.minor.patch" plus the pre-release tag if one is set (e.g.
// "1.2.0-beta"). Build metadata is deliberately excluded so the user agent
// is stable across builds of the same release and does not leak build
// details to peers.
func UserAgent() string {
	v := fmt.Sprintf("%d.%d.%d", Major, Minor, Patch)

	if preRelease := normalizeVerString(PreRelease); preRelease != "" {
		v = fmt.Sprintf("%s-%s", v, preRelease)
	}

	return v
}

// normalizeVerString returns the passed string stripped of all characters which
// are not valid according to the semantic versioning guidelines for pre-release
// version and build metadata strings.  In particular they MUST only contain
// characters in semanticAlphabet.
func normalizeVerString(str string) string {
	var result bytes.Buffer
	for _, r := range str {
		if strings.ContainsRune(semanticAlphabet, r) {
			result.WriteRune(r)
		}
	}
	return result.String()
}
