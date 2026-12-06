import Foundation

/// The routes bundled in the app's `Routes/` folder (issue #7). New routes are added
/// by dropping a .gpx file into `Tamalpais/Routes/` and rebuilding; syncing routes
/// from the phone needs App Groups, which a free Apple ID can't use.
enum RouteLibrary {
    struct Entry: Equatable {
        var name: String
        var url: URL
    }

    /// Bundled routes sorted by name. Files that fail to parse are skipped.
    static func bundled(in bundle: Bundle = .main) -> [Entry] {
        guard let dir = bundle.resourceURL?.appendingPathComponent("Routes", isDirectory: true),
              let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return entries(from: urls.filter { $0.pathExtension.lowercased() == "gpx" })
    }

    static func entries(from urls: [URL]) -> [Entry] {
        urls.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let gpx = try? GPXParser.parse(data, fallbackName: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            return Entry(name: gpx.name, url: url)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func load(_ entry: Entry) throws -> Route {
        let data = try Data(contentsOf: entry.url)
        return Route(try GPXParser.parse(data, fallbackName: entry.url.deletingPathExtension().lastPathComponent))
    }
}
