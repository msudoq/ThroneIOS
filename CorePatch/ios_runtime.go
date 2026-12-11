package mobile

import (
	"math"
	"runtime"
	runtimeDebug "runtime/debug"
	"sync/atomic"
)

var (
	sUnderNetworkExtension atomic.Bool
	sIncludeAllNetworks    atomic.Bool
	sMemoryLimitEnabled    atomic.Bool
)

// SetNetworkExtensionOptions configures Apple NetworkExtension flags queried by sing-box.
func SetNetworkExtensionOptions(underNetworkExtension bool, includeAllNetworks bool) {
	sUnderNetworkExtension.Store(underNetworkExtension)
	sIncludeAllNetworks.Store(includeAllNetworks)
}

// SetMemoryLimit applies a conservative Go heap cap for iOS PacketTunnelProvider (50 MiB Jetsam limit).
func SetMemoryLimit(enabled bool) {
	sMemoryLimitEnabled.Store(enabled)
	if enabled {
		runtimeDebug.SetGCPercent(10)
		runtimeDebug.SetMemoryLimit(38 * 1024 * 1024)
	} else {
		runtimeDebug.SetGCPercent(100)
		runtimeDebug.SetMemoryLimit(math.MaxInt64)
	}
}

// SetMemoryLimitMB applies an explicit soft memory limit in MiB (<= 0 disables the limit).
func SetMemoryLimitMB(limitMB int32) {
	if limitMB > 0 {
		sMemoryLimitEnabled.Store(true)
		runtimeDebug.SetGCPercent(10)
		runtimeDebug.SetMemoryLimit(int64(limitMB) * 1024 * 1024)
	} else {
		sMemoryLimitEnabled.Store(false)
		runtimeDebug.SetGCPercent(100)
		runtimeDebug.SetMemoryLimit(math.MaxInt64)
	}
}

// FreeOSMemory runs GC and returns unused heap pages to the OS on memory pressure warnings.
func FreeOSMemory() {
	runtime.GC()
	runtimeDebug.FreeOSMemory()
}

// MemoryInUse returns current Go heap allocated bytes for diagnostics and Jetsam monitoring.
func MemoryInUse() int64 {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	return int64(m.Alloc)
}
