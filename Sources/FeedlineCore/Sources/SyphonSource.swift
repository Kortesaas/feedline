import CSyphon
import Foundation

/// Receives frames that Resolume, HeavyM and other programs share on the graphics chip.
public final class SyphonSource: VideoSource {
    private var client: SyphonMetalClient?
    private let work = DispatchQueue(label: "Feedline Syphon", qos: .userInteractive)

    public override func refresh() {
        DispatchQueue.main.async { self.connect() }
    }

    public override func stop() {
        DispatchQueue.main.async {
            self.client?.stop()
            self.client = nil
            super.stop()
        }
    }

    private func connect() {
        if let client {
            if client.isValid { return }
            client.stop()
            self.client = nil
            publish(nil)
        }
        guard case .syphon(let app, let name) = kind, let server = Self.servers().first(where: { $0.app == app && $0.name == name }) else { return }
        let client = SyphonMetalClient(serverDescription: server.description, device: GPU.device, options: nil) { [weak self] client in
            guard let self else { return }
            self.work.async { self.receive(client) }
        }
        self.client = client
        work.async { self.receive(client) }
    }

    private func receive(_ client: SyphonMetalClient) {
        guard let texture = client.newFrameImage() else { return }
        publish(SourceFrame(color: texture, isFlipped: true, time: HostTime.now))
    }

    public struct Server {
        public let app: String
        public let name: String
        let description: [String: any NSCoding]
    }

    /// Must be called on the main thread.
    public static func servers() -> [Server] {
        SyphonServerDirectory.shared().servers.map { description in
            Server(app: description[SyphonServerDescriptionAppNameKey] as? String ?? "",
                   name: description[SyphonServerDescriptionNameKey] as? String ?? "", description: description)
        }
    }
}
