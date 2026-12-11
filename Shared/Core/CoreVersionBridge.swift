import Foundation
import ThroneCore

public struct CoreVersionInfo: Sendable {
    public let singBoxVersion: String
    public let xrayVersion: String
    public let goVersion: String

    public static func current() -> CoreVersionInfo {
        CoreVersionInfo(
            singBoxVersion: MobileVersion(),
            xrayVersion: MobileXrayVersion(),
            goVersion: MobileGoVersion()
        )
    }

    public static func configureRuntime(underNetworkExtension: Bool, includeAllNetworks: Bool, memoryLimitMB: Int32 = 38) {
        MobileSetNetworkExtensionOptions(underNetworkExtension, includeAllNetworks)
        MobileSetMemoryLimitMB(memoryLimitMB)
    }
}
