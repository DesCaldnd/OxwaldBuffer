package telemetry

import (
	"fmt"
	"math"
	"regexp"
	"unicode/utf8"

	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
)

// Request limits (CONTRACT.md §15, telemetry.proto). Beyond them a report
// is rejected with INVALID_ARGUMENT/MALFORMED_REQUEST and `field`.
const (
	MaxRequestBytes  = 512 << 10
	MaxCounters      = 64
	MaxHistograms    = 16
	MaxErrors        = 20
	MaxCounterValue  = 1_000_000
	HistogramBuckets = 10
	// MaxObservationSeconds bounds sum_seconds per observation (sum ≤
	// observations × this), so the accumulated sum stays finite.
	MaxObservationSeconds = 1e7

	maxNameLen        = 32
	maxAppVersionLen  = 64
	maxOSVersionLen   = 64
	maxCoreVersionLen = 32
	maxDeviceModelLen = 64
	maxBuildModeLen   = 16
	maxErrorTypeLen   = 128
	maxMessageLen     = 1024
	maxStackBytes     = 16 << 10
	maxFingerprintLen = 64
	maxPrereleaseLen  = 16
)

// bucketBounds are the finite upper bounds of the fixed client histogram
// buckets (seconds); the 10th bucket is +Inf.
var bucketBounds = [HistogramBuckets - 1]float64{0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30}

// semverRe is the SemVer 2.0 grammar used for client versions (same as the
// service's client_version check, CONTRACT.md §13.5; a leading "v" is
// tolerated).
var semverRe = regexp.MustCompile(`^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$`)

var (
	nameRe        = regexp.MustCompile(`^[a-z0-9_]{1,32}$`)
	reasonRe      = regexp.MustCompile(`^[a-z0-9_]{0,32}$`)
	fingerprintRe = regexp.MustCompile(`^[0-9A-Fa-f]{0,64}$`)
)

// platformLabels maps the accepted platforms to their label values.
var platformLabels = map[bufferv1.Platform]string{
	bufferv1.Platform_PLATFORM_ANDROID: "android",
	bufferv1.Platform_PLATFORM_IOS:     "ios",
	bufferv1.Platform_PLATFORM_MACOS:   "macos",
	bufferv1.Platform_PLATFORM_WINDOWS: "windows",
	bufferv1.Platform_PLATFORM_LINUX:   "linux",
}

// Error kind label values. Unknown (newer) non-zero kinds are "other".
const (
	KindDartException = "dart_exception"
	KindFlutterError  = "flutter_error"
	KindIsolateError  = "isolate_error"
	KindNativeCrash   = "native_crash"
	KindANR           = "anr"
	KindOther         = "other"
)

// allKinds lists the kind label values (pre-initialized series).
var allKinds = []string{KindDartException, KindFlutterError, KindIsolateError, KindNativeCrash, KindANR, KindOther}

func kindLabel(k bufferv1.ErrorKind) string {
	switch k {
	case bufferv1.ErrorKind_ERROR_KIND_DART_EXCEPTION:
		return KindDartException
	case bufferv1.ErrorKind_ERROR_KIND_FLUTTER_ERROR:
		return KindFlutterError
	case bufferv1.ErrorKind_ERROR_KIND_ISOLATE_ERROR:
		return KindIsolateError
	case bufferv1.ErrorKind_ERROR_KIND_NATIVE_CRASH:
		return KindNativeCrash
	case bufferv1.ErrorKind_ERROR_KIND_ANR:
		return KindANR
	default:
		return KindOther
	}
}

// normalizeVersion returns the label form of a SemVer string:
// "MAJOR.MINOR.PATCH" plus "-<prerelease>" (truncated to 16 characters),
// build metadata dropped. ok is false if v is not SemVer.
func normalizeVersion(v string) (string, bool) {
	m := semverRe.FindStringSubmatch(v)
	if m == nil {
		return "", false
	}
	out := m[1] + "." + m[2] + "." + m[3]
	if pre := m[4]; pre != "" {
		if len(pre) > maxPrereleaseLen {
			pre = pre[:maxPrereleaseLen]
		}
		out += "-" + pre
	}
	return out, true
}

func tooLong(s string, n int) bool { return utf8.RuneCountInString(s) > n }

// validate checks req against the contract limits. It returns the platform
// label and the normalized client version.
func validate(req *bufferv1.ReportRequest) (platform, version string, err error) {
	if proto.Size(req) > MaxRequestBytes {
		return "", "", apierr.Malformed("request")
	}
	c := req.GetClient()
	if c == nil {
		return "", "", apierr.Malformed("client")
	}
	platform, ok := platformLabels[c.GetPlatform()]
	if !ok {
		return "", "", apierr.Malformed("client.platform")
	}
	if tooLong(c.GetAppVersion(), maxAppVersionLen) {
		return "", "", apierr.Malformed("client.app_version")
	}
	if version, ok = normalizeVersion(c.GetAppVersion()); !ok {
		return "", "", apierr.Malformed("client.app_version")
	}
	for _, f := range []struct {
		name string
		v    string
		max  int
	}{
		{"client.os_version", c.GetOsVersion(), maxOSVersionLen},
		{"client.core_version", c.GetCoreVersion(), maxCoreVersionLen},
		{"client.device_model", c.GetDeviceModel(), maxDeviceModelLen},
		{"client.build_mode", c.GetBuildMode(), maxBuildModeLen},
	} {
		if tooLong(f.v, f.max) {
			return "", "", apierr.Malformed(f.name)
		}
	}
	if len(req.GetCounters()) > MaxCounters {
		return "", "", apierr.Malformed("counters")
	}
	for i, cv := range req.GetCounters() {
		switch {
		case !nameRe.MatchString(cv.GetName()):
			return "", "", apierr.Malformed(fmt.Sprintf("counters[%d].name", i))
		case !reasonRe.MatchString(cv.GetReason()):
			return "", "", apierr.Malformed(fmt.Sprintf("counters[%d].reason", i))
		case cv.GetValue() > MaxCounterValue:
			return "", "", apierr.Malformed(fmt.Sprintf("counters[%d].value", i))
		}
	}
	if len(req.GetHistograms()) > MaxHistograms {
		return "", "", apierr.Malformed("histograms")
	}
	for i, h := range req.GetHistograms() {
		s := h.GetSumSeconds()
		var total uint64
		bucketsOK := len(h.GetBucketCounts()) == HistogramBuckets
		for _, n := range h.GetBucketCounts() {
			// Like counter values: bounded, so the accumulated buckets
			// cannot wrap and stay monotonic.
			if n > MaxCounterValue {
				bucketsOK = false
			}
			total += n
		}
		switch {
		case !nameRe.MatchString(h.GetName()):
			return "", "", apierr.Malformed(fmt.Sprintf("histograms[%d].name", i))
		case !bucketsOK:
			return "", "", apierr.Malformed(fmt.Sprintf("histograms[%d].bucket_counts", i))
		case math.IsNaN(s) || math.IsInf(s, 0) || s < 0 || s > float64(total)*MaxObservationSeconds:
			return "", "", apierr.Malformed(fmt.Sprintf("histograms[%d].sum_seconds", i))
		}
	}
	if len(req.GetErrors()) > MaxErrors {
		return "", "", apierr.Malformed("errors")
	}
	for i, e := range req.GetErrors() {
		field := func(f string) error { return apierr.Malformed(fmt.Sprintf("errors[%d].%s", i, f)) }
		switch {
		case e.GetKind() == bufferv1.ErrorKind_ERROR_KIND_UNSPECIFIED || e.GetKind() < 0:
			return "", "", field("kind")
		case tooLong(e.GetType(), maxErrorTypeLen):
			return "", "", field("type")
		case tooLong(e.GetMessage(), maxMessageLen):
			return "", "", field("message")
		case len(e.GetStackTrace()) > maxStackBytes:
			return "", "", field("stack_trace")
		case !fingerprintRe.MatchString(e.GetFingerprint()):
			return "", "", field("fingerprint")
		case e.GetOccurredAt() != nil && e.GetOccurredAt().CheckValid() != nil:
			return "", "", field("occurred_at")
		}
		if v := e.GetAppVersion(); v != "" {
			if _, ok := normalizeVersion(v); !ok || tooLong(v, maxAppVersionLen) {
				return "", "", field("app_version")
			}
		}
	}
	return platform, version, nil
}
