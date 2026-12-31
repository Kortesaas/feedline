import Darwin
import Foundation
import Network
import SystemConfiguration

public struct NetworkAdapter: Hashable, Identifiable, Sendable {
    /// The name the system uses, such as en0.
    public let id: String
    public let title: String
    public let address: String
}

/// The network adapters of this Mac, also those without a way to the internet.
public final class NetworkAdapters: @unchecked Sendable {
    public static let shared = NetworkAdapters()
    private let lock = NSLock()
    private var found: [Int: [NWInterface]] = [:]
    private let monitors = [NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .wiredEthernet), NWPathMonitor(requiredInterfaceType: .wifi), NWPathMonitor(requiredInterfaceType: .loopback)]

    private init() {
        let queue = DispatchQueue(label: "Feedline network adapters")
        for (index, monitor) in monitors.enumerated() {
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                self.lock.withLock { self.found[index] = path.availableInterfaces }
            }
            monitor.start(queue: queue)
        }
    }

    func interface(_ name: String) -> NWInterface? { lock.withLock { found.values.joined().first { $0.name == name } } }

    /// Adapters that are connected and have an IPv4 address.
    public func list() -> [NetworkAdapter] {
        let titles = Self.titles()
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var list: [NetworkAdapter] = []
        for entry in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING) else { continue }
            let name = String(cString: entry.ifa_name)
            guard let title = titles[name], !list.contains(where: { $0.id == name }) else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { place in
                _ = inet_ntop(AF_INET, &place.pointee.sin_addr, &text, socklen_t(text.count))
            }
            list.append(NetworkAdapter(id: name, title: title, address: String(cString: text)))
        }
        return list
    }

    public static func title(_ name: String) -> String { titles()[name] ?? name }

    private static func titles() -> [String: String] {
        var titles: [String: String] = [:]
        for interface in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            titles[name] = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? name
        }
        return titles
    }
}
