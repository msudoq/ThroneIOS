import Darwin
import Foundation
import Network
import NetworkExtension
import ThroneCore

private let kSysProtoControl: Int32 = 2
private let kUtunOptIfname: Int32 = 2

final class SwiftStringIterator: NSObject, MobileStringIteratorProtocol {
    private let items: [String]
    private var index = 0

    init(_ items: [String]) {
        self.items = items
        super.init()
    }

    func hasNext() -> Bool { index < items.count }
    func len() -> Int32 { Int32(items.count) }
    func next() -> String {
        guard index < items.count else { return "" }
        defer { index += 1 }
        return items[index]
    }
}

final class SwiftNetworkInterfaceIterator: NSObject, MobileNetworkInterfaceIteratorProtocol {
    private let items: [MobileNetworkInterface]
    private var index = 0

    init(_ items: [MobileNetworkInterface]) {
        self.items = items
        super.init()
    }

    func hasNext() -> Bool { index < items.count }
    func next() -> MobileNetworkInterface? {
        guard index < items.count else { return nil }
        defer { index += 1 }
        return items[index]
    }
}

/// Implements sing-box / ThroneCore `MobilePlatformInterfaceProtocol` over Apple `NEPacketTunnelProvider`
/// and `NWPathMonitor`.
final class TunnelPlatformInterface: NSObject, MobilePlatformInterfaceProtocol, @unchecked Sendable {
    private weak var provider: NEPacketTunnelProvider?
    private let logBuffer: TunnelLogBuffer
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "throne.tunnel.nwpath")
    private var lastInterfaceName: String = ""
    var onNetworkChanged: ((String) -> Void)?

    init(provider: NEPacketTunnelProvider, logBuffer: TunnelLogBuffer) {
        self.provider = provider
        self.logBuffer = logBuffer
        super.init()
    }

    // MARK: - TUN Setup

    func openTun(_ options: MobileTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        guard let provider else {
            throw NSError(domain: "ThroneTunnel", code: 1, userInfo: [NSLocalizedDescriptionKey: "Tunnel provider deallocated"])
        }
        guard let options else {
            throw NSError(domain: "ThroneTunnel", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing MobileTunOptions"])
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let mtu = options.getMTU()
        if mtu > 0 {
            settings.mtu = NSNumber(value: mtu)
        }

        let autoRoute = options.getAutoRoute()

        // IPv4
        var v4Addresses: [String] = []
        var v4Masks: [String] = []
        if let iter = options.getInet4Address() {
            while iter.hasNext(), let prefix = iter.next() {
                v4Addresses.append(prefix.address())
                v4Masks.append(prefix.mask())
            }
        }
        if !v4Addresses.isEmpty {
            let v4 = NEIPv4Settings(addresses: v4Addresses, subnetMasks: v4Masks)
            var includedRoutes: [NEIPv4Route] = []
            if let routeIter = options.getInet4RouteAddress() {
                while routeIter.hasNext(), let p = routeIter.next() {
                    includedRoutes.append(NEIPv4Route(destinationAddress: p.address(), subnetMask: p.mask()))
                }
            }
            if includedRoutes.isEmpty && autoRoute {
                includedRoutes = [NEIPv4Route.default()]
            }
            v4.includedRoutes = includedRoutes

            var excludedRoutes: [NEIPv4Route] = []
            if let exclIter = options.getInet4RouteExcludeAddress() {
                while exclIter.hasNext(), let p = exclIter.next() {
                    excludedRoutes.append(NEIPv4Route(destinationAddress: p.address(), subnetMask: p.mask()))
                }
            }
            v4.excludedRoutes = excludedRoutes
            settings.ipv4Settings = v4
        }

        // IPv6
        var v6Addresses: [String] = []
        var v6Prefixes: [NSNumber] = []
        if let iter = options.getInet6Address() {
            while iter.hasNext(), let prefix = iter.next() {
                v6Addresses.append(prefix.address())
                v6Prefixes.append(NSNumber(value: prefix.prefix()))
            }
        }
        if !v6Addresses.isEmpty {
            let v6 = NEIPv6Settings(addresses: v6Addresses, networkPrefixLengths: v6Prefixes)
            var includedRoutes: [NEIPv6Route] = []
            if let routeIter = options.getInet6RouteAddress() {
                while routeIter.hasNext(), let p = routeIter.next() {
                    includedRoutes.append(NEIPv6Route(destinationAddress: p.address(), networkPrefixLength: NSNumber(value: p.prefix())))
                }
            }
            if includedRoutes.isEmpty && autoRoute {
                includedRoutes = [NEIPv6Route.default()]
            }
            v6.includedRoutes = includedRoutes

            var excludedRoutes: [NEIPv6Route] = []
            if let exclIter = options.getInet6RouteExcludeAddress() {
                while exclIter.hasNext(), let p = exclIter.next() {
                    excludedRoutes.append(NEIPv6Route(destinationAddress: p.address(), networkPrefixLength: NSNumber(value: p.prefix())))
                }
            }
            v6.excludedRoutes = excludedRoutes
            settings.ipv6Settings = v6
        }

        // DNS
        var dnsServers: [String] = []
        if let dnsIter = try? options.getDNSServerAddress() {
            while dnsIter.hasNext() {
                let addr = dnsIter.next()
                if !addr.isEmpty { dnsServers.append(addr) }
            }
        }
        if dnsServers.isEmpty {
            dnsServers = ["172.19.0.2"]
        }
        let dnsSettings = NEDNSSettings(servers: dnsServers)
        dnsSettings.matchDomains = [""]
        settings.dnsSettings = dnsSettings

        // Optional local HTTP proxy
        if options.isHTTPProxyEnabled() {
            let host = options.getHTTPProxyServer()
            let port = Int(options.getHTTPProxyServerPort())
            if !host.isEmpty && port > 0 {
                let proxy = NEProxySettings()
                let server = NEProxyServer(address: host, port: port)
                proxy.httpEnabled = true
                proxy.httpServer = server
                proxy.httpsEnabled = true
                proxy.httpsServer = server
                var bypass: [String] = []
                if let bypassIter = options.getHTTPProxyBypassDomain() {
                    while bypassIter.hasNext() { bypass.append(bypassIter.next()) }
                }
                proxy.exceptionList = bypass
                settings.proxySettings = proxy
            }
        }

        let semaphore = DispatchSemaphore(value: 0)
        var applyError: Error?
        provider.setTunnelNetworkSettings(settings) { err in
            applyError = err
            semaphore.signal()
        }
        semaphore.wait()

        if let applyError {
            throw applyError
        }

        let tunFd = resolveTunnelFileDescriptor(provider: provider)
        guard tunFd >= 0 else {
            throw NSError(domain: "ThroneTunnel", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to acquire utun file descriptor"])
        }
        logBuffer.appendLocal("TUN opened (fd=\(tunFd), mtu=\(mtu))")
        ret0_?.pointee = tunFd
    }

    private func resolveTunnelFileDescriptor(provider: NEPacketTunnelProvider) -> Int32 {
        if let fd = provider.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32, fd >= 0 {
            return fd
        }
        var buf = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        for fd in Int32(0)..<Int32(1024) {
            var len = socklen_t(buf.count)
            if Darwin.getsockopt(fd, kSysProtoControl, kUtunOptIfname, &buf, &len) == 0 {
                let name = String(cString: buf)
                if name.hasPrefix("utun") {
                    return fd
                }
            }
        }
        return -1
    }

    // MARK: - Network Interface Monitor

    func startDefaultInterfaceMonitor(_ listener: MobileInterfaceUpdateListenerProtocol?) throws {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak listener] path in
            guard let self else { return }
            let iface = path.availableInterfaces.first { $0.type != .other } ?? path.availableInterfaces.first
            let name = iface?.name ?? ""
            let index = name.isEmpty ? 0 : Int32(if_nametoindex(name))
            listener?.updateDefaultInterface(
                name,
                interfaceIndex: index,
                isExpensive: path.isExpensive,
                isConstrained: path.isConstrained
            )
            if !name.isEmpty && name != self.lastInterfaceName {
                let previous = self.lastInterfaceName
                self.lastInterfaceName = name
                if !previous.isEmpty {
                    self.onNetworkChanged?(name)
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    func closeDefaultInterfaceMonitor(_ listener: MobileInterfaceUpdateListenerProtocol?) throws {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func getInterfaces() throws -> MobileNetworkInterfaceIteratorProtocol {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrsPtr) == 0, let first = ifaddrsPtr else {
            return SwiftNetworkInterfaceIterator([])
        }
        defer { freeifaddrs(ifaddrsPtr) }

        var grouped: [String: (flags: Int32, addrs: [String])] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            if let sa = current.pointee.ifa_addr {
                let family = Int32(sa.pointee.sa_family)
                if family == AF_INET || family == AF_INET6 {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let saLen = socklen_t(sa.pointee.sa_len)
                    if getnameinfo(sa, saLen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuf).split(separator: "%").first.map(String.init) ?? ""
                        if !ip.isEmpty {
                            let prefixLen = family == AF_INET ? 32 : 128
                            var entry = grouped[name] ?? (flags: flags, addrs: [])
                            entry.addrs.append("\(ip)/\(prefixLen)")
                            grouped[name] = entry
                        }
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }

        let result: [MobileNetworkInterface] = grouped.map { name, info in
            let obj = MobileNetworkInterface()
            obj.name = name
            obj.index = Int32(if_nametoindex(name))
            obj.flags = info.flags
            obj.addresses = SwiftStringIterator(info.addrs)
            if name.hasPrefix("en") { obj.type = MobileInterfaceTypeWIFI }
            else if name.hasPrefix("pdp_ip") { obj.type = MobileInterfaceTypeCellular }
            else { obj.type = MobileInterfaceTypeOther }
            return obj
        }
        return SwiftNetworkInterfaceIterator(result)
    }

    // MARK: - Platform Stubs (iOS)

    func autoDetectInterfaceControl(_ fd: Int32) throws {}
    func usePlatformAutoDetectInterfaceControl() -> Bool { false }
    func useProcFS() -> Bool { false }
    func localDNSTransport() -> MobileLocalDNSTransportProtocol? { nil }
    func readWIFIState() -> MobileWIFIState? { nil }
    func clearDNSCache() {}
    func sendNotification(_ notification: MobileNotification?) throws {}
    func cancelNotification(_ identifier: String?, typeID: Int32) throws {}

    func findConnectionOwner(
        _ ipProtocol: Int32,
        sourceAddress: String?,
        sourcePort: Int32,
        destinationAddress: String?,
        destinationPort: Int32
    ) throws -> MobileConnectionOwner {
        MobileConnectionOwner()
    }

    func packageNamesByUid(_ uid: Int32) throws -> MobileStringIteratorProtocol {
        SwiftStringIterator([])
    }
}
