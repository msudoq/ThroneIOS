import Foundation
import NetworkExtension
import ThroneCore

public final class PacketTunnelProvider: NEPacketTunnelProvider {
    public override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        CoreVersionInfo.configureRuntime(underNetworkExtension: true, includeAllNetworks: false, memoryLimitMB: 38)
        let setupOptions = MobileSetupOptions()
        setupOptions.basePath = AppEnvironment.coreBaseDirectory.path
        setupOptions.workingPath = AppEnvironment.coreWorkingDirectory.path
        setupOptions.tempPath = AppEnvironment.coreTempDirectory.path
        setupOptions.logMaxLines = 1000
        setupOptions.debug = false

        var setupError: NSError?
        MobileSetup(setupOptions, &setupError)
        if let setupError {
            completionHandler(setupError)
            return
        }
        completionHandler(nil)
    }

    public override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        MobileFreeOSMemory()
        completionHandler()
    }

    public override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        let info = CoreVersionInfo.current()
        let payload: [String: String] = [
            "singBox": info.singBoxVersion,
            "xray": info.xrayVersion,
            "go": info.goVersion
        ]
        completionHandler?(try? JSONSerialization.data(withJSONObject: payload))
    }
}
