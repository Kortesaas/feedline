import Foundation

/// A whole setup in one file: sources, texts, multiviews, what each bridge shows and the pictures.
public struct ShowFile: Codable {
    public struct Failure: LocalizedError { public let errorDescription: String? }

    private var feedline = 1
    public var state: SavedState
    private var pictures: [String: Data] = [:]

    public init(_ state: SavedState, pictures store: Pictures = .shared) {
        self.state = state
        // These belong to this Mac or this moment.
        self.state.onAir = []
        self.state.adapter = nil
        for source in state.sources {
            if case .picture(let file) = source.kind { pictures[file] = try? Data(contentsOf: store.folder.appending(path: file)) }
        }
    }

    public init(contentsOf url: URL) throws {
        guard let data = try? Data(contentsOf: url), let show = try? JSONDecoder().decode(ShowFile.self, from: data) else {
            throw Failure(errorDescription: "“\(url.lastPathComponent)” isn't a Feedline show.")
        }
        guard show.feedline == 1 else { throw Failure(errorDescription: "“\(url.lastPathComponent)” was made with a newer version of Feedline.") }
        self = show
    }

    public func write(to url: URL) throws { try JSONEncoder().encode(self).write(to: url, options: .atomic) }

    /// Adds the pictures to the library and gives back the state that fits their names there.
    public func unpack(into store: Pictures = .shared) throws -> SavedState {
        var state = state
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var names: [String: String] = [:]
        for (file, data) in pictures {
            // A name from a file must not lead anywhere else.
            let name = (file as NSString).lastPathComponent
            guard !name.isEmpty, name != "/", !name.hasPrefix(".") else { continue }
            let url = folder.appending(path: name)
            try data.write(to: url)
            names[file] = try? store.add(url)
        }
        for index in state.sources.indices {
            if case .picture(let file) = state.sources[index].kind { state.sources[index].kind = .picture(file: names[file] ?? (file as NSString).lastPathComponent) }
        }
        return state
    }
}
