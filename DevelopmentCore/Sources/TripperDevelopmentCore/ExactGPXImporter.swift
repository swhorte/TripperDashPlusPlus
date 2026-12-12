import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Lossless GPX track geometry and track-segment boundaries.
/// This deliberately does not use GPX routes (<rte>) or MapKit directions.
public struct ImportedGPXTrack: Sendable {
    public let name: String?
    public let segments: [[TrackCoordinate]]
    public var pointCount: Int { segments.reduce(0) { $0 + $1.count } }
    public var segmentCount: Int { segments.count }
}

/// Strict GPX track parser: preserves source point order, repeated points,
/// overlapping legs and <trkseg> boundaries. Waypoints and <rtept> are ignored.
/// Invalid latitude/longitude rejects the file rather than silently moving a point.
public enum ExactGPXImporter {
    public enum ImportError: Error { case invalidXML, noTrack, invalidCoordinate }

    public static func parse(_ data: Data) throws -> ImportedGPXTrack {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            if delegate.invalidCoordinate { throw ImportError.invalidCoordinate }
            throw ImportError.invalidXML
        }
        guard delegate.segments.contains(where: { !$0.isEmpty }) else {
            throw ImportError.noTrack
        }
        return ImportedGPXTrack(name: delegate.trackName,
                                segments: delegate.segments.filter { !$0.isEmpty })
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var segments: [[TrackCoordinate]] = []
        var trackName: String?
        var invalidCoordinate = false
        private var inTrack = false
        private var inSegment = false
        private var inTrackName = false
        private var nameBuffer = ""
        private var currentSegment: [TrackCoordinate] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let element = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch element {
            case "trk":
                inTrack = true
            case "trkseg" where inTrack:
                inSegment = true
                currentSegment = []
            case "name" where inTrack && !inSegment && trackName == nil:
                inTrackName = true
                nameBuffer = ""
            case "trkpt" where inTrack && inSegment:
                guard let latText = attributeDict["lat"],
                      let lonText = attributeDict["lon"],
                      let lat = Double(latText), let lon = Double(lonText) else {
                    invalidCoordinate = true
                    parser.abortParsing()
                    return
                }
                let point = TrackCoordinate(latitude: lat, longitude: lon)
                guard point.isValid else {
                    invalidCoordinate = true
                    parser.abortParsing()
                    return
                }
                currentSegment.append(point)
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTrackName { nameBuffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            let element = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch element {
            case "name" where inTrackName:
                trackName = nameBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                inTrackName = false
            case "trkseg" where inSegment:
                segments.append(currentSegment)
                currentSegment = []
                inSegment = false
            case "trk":
                inTrack = false
            default: break
            }
        }
    }
}
