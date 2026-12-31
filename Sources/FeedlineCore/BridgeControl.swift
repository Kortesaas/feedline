import Foundation
import Network

/// What a bridge reports about itself.
public struct BridgeStatus: Equatable, Sendable {
    public var name = ""
    public var uniqueID = ""
    public var software = ""
    public var address = ""
    public var streamState = ""
    public var fields: [String: [String: String]] = [:]

    public init() {}

    public var isReceiving: Bool { !streamState.isEmpty && streamState != "Idle" }

    mutating func apply(block: String, _ values: [String: String]) {
        fields[block, default: [:]].merge(values) { $1 }
        switch block {
        case "IDENTITY":
            name = values["Label"] ?? name
            uniqueID = values["Unique ID"] ?? uniqueID
        case "VERSION":
            software = values["Software Release"] ?? software
        case "STREAM STATE":
            streamState = values["Status"] ?? streamState
        default: break
        }
    }
}

/// Splits the bridge's text protocol into blocks: a heading, `Name: value` lines and a blank line.
public struct BlockParser {
    private var pending = Data()
    private var heading: String?
    private var values: [String: String] = [:]

    public init() {}

    public mutating func append(_ data: Data) -> [(name: String, values: [String: String])] {
        pending.append(data)
        var blocks: [(String, [String: String])] = []
        while let end = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces.union(.newlines))
            pending = Data(pending[pending.index(after: end)...])
            if line.isEmpty {
                if let heading { blocks.append((heading, values)) }
                heading = nil
                values = [:]
            } else if heading == nil {
                heading = line.hasSuffix(":") ? String(line.dropLast()) : line
            } else if let colon = line.firstIndex(of: ":") {
                values[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return blocks
    }
}

/// Stays connected to a bridge's control port and follows its status.
public final class BridgeControl {
    public static let port: UInt16 = 9977
    private let endpoint: NWEndpoint
    private let queue = DispatchQueue(label: "Feedline bridge control")
    private var connection: NWConnection?
    private var parser = BlockParser()
    private var attempt = 0
    private var status = BridgeStatus()
    private var stopped = false
    private var adapter: String?
    /// Called with nil when the bridge can't be reached.
    public var onStatus: ((BridgeStatus?) -> Void)?

    public init(endpoint: NWEndpoint) { self.endpoint = endpoint }

    public convenience init(host: String, port: UInt16 = BridgeControl.port) {
        self.init(endpoint: .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!))
    }

    /// Talks to the bridge through one network adapter only, or nil to leave it to the system.
    public func use(adapter: String?) {
        queue.async {
            guard self.adapter != adapter else { return }
            self.adapter = adapter
            if self.connection != nil { self.reconnect(after: 0.1) }
        }
    }

    public func start() { queue.async { self.connect() } }

    public func stop() {
        queue.async {
            self.stopped = true
            self.connection?.cancel()
            self.connection = nil
        }
    }

    public func rename(_ name: String) {
        let clean = String(name.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(64))
        send("IDENTITY:\nLabel: \(clean)\n\n")
    }

    private func send(_ text: String) {
        queue.async { self.connection?.send(content: Data(text.utf8), completion: .idempotent) }
    }

    private func connect() {
        guard !stopped else { return }
        parser = BlockParser()
        let options = NWProtocolTCP.Options()
        options.enableKeepalive = true
        options.keepaliveIdle = 3
        options.keepaliveInterval = 2
        options.keepaliveCount = 2
        options.connectionTimeout = 3
        let parameters = NWParameters(tls: nil, tcp: options)
        if let adapter {
            guard let interface = NetworkAdapters.shared.interface(adapter) else { reconnect(); return }
            parameters.requiredInterface = interface
        }
        // The stream goes to the address found here, and bridges take it over IPv4.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint {
                    self.status.address = "\(host)".components(separatedBy: "%")[0]
                }
                self.receive(connection)
            case .failed, .waiting: self.reconnect()
            default: break
            }
        }
        connection.start(queue: queue)
        // Without permission for the local network a connection just hangs, with no error.
        queue.asyncAfter(deadline: .now() + 4) { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection, connection.state != .ready else { return }
            self.reconnect()
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, self.connection === connection else { return }
            if let data {
                let blocks = self.parser.append(data)
                for block in blocks { self.status.apply(block: block.name, block.values) }
                if !blocks.isEmpty && !self.status.uniqueID.isEmpty { self.onStatus?(self.status) }
            }
            if done || error != nil { self.reconnect() } else { self.receive(connection) }
        }
    }

    private func reconnect(after seconds: Double = 2) {
        connection?.cancel()
        connection = nil
        onStatus?(nil)
        attempt += 1
        let current = attempt
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self, self.attempt == current { self.connect() }
        }
    }
}
