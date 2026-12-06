import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reads a GPX 1.0/1.1 file into a route: track points (`trkpt`) across every track
/// and segment, or route points (`rtept`) when the file has no track. Waypoints,
/// elevation and time are ignored. Pure Foundation, unit-tested in CI.
enum GPXParser {
    enum ParseError: Error, Equatable {
        case malformed(String)
        case tooFewPoints
    }

    static func parse(_ data: Data, fallbackName: String = "Route") throws -> ParsedGPX {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw ParseError.malformed(parser.parserError.map { String(describing: $0) } ?? "unknown")
        }
        let points = delegate.track.count >= 2 ? delegate.track : delegate.route
        guard points.count >= 2 else { throw ParseError.tooFewPoints }
        let name = delegate.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedGPX(name: (name?.isEmpty == false ? name! : fallbackName), points: points)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var track: [Coordinate] = []
        var route: [Coordinate] = []
        var name: String?
        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let el = Self.local(elementName)
            path.append(el)
            text = ""
            guard el == "trkpt" || el == "rtept",
                  let lat = attributes["lat"].flatMap(Double.init),
                  let lon = attributes["lon"].flatMap(Double.init),
                  lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return }
            if el == "trkpt" { track.append(Coordinate(latitude: lat, longitude: lon)) }
            else { route.append(Coordinate(latitude: lat, longitude: lon)) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            let el = Self.local(elementName)
            // First name found under metadata, trk or rte (not a point's name).
            if el == "name", name == nil, path.count >= 2,
               ["metadata", "trk", "rte"].contains(path[path.count - 2]) {
                name = text
            }
            if !path.isEmpty { path.removeLast() }
        }

        private static func local(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init) ?? name
        }
    }
}

struct ParsedGPX: Equatable {
    var name: String
    var points: [Coordinate]
}
