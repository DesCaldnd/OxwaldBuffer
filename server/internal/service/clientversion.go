package service

import (
	"regexp"
	"strconv"
)

// resumeMinVersion is the first client version that resumes interrupted
// uploads (contract v1.2 clients report client_version ≥ 1.4.0, §13.5).
var resumeMinVersion = [3]uint64{1, 4, 0}

var semverRe = regexp.MustCompile(`^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$`)

// clientVersionAtLeast reports whether the semver v is ≥ min (empty or
// unparseable = old; a pre-release sorts before its release, as in
// CONTRACT.md §13.5).
func clientVersionAtLeast(v string, minV [3]uint64) bool {
	m := semverRe.FindStringSubmatch(v)
	if m == nil {
		return false
	}
	for i := range 3 {
		n, err := strconv.ParseUint(m[i+1], 10, 64)
		if err != nil {
			return false
		}
		if n != minV[i] {
			return n > minV[i]
		}
	}
	return m[4] == "" // 1.4.0-beta < 1.4.0
}
