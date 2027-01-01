import Foundation

/// Strict semantic version parser & comparator supporting prerelease tags (e.g. `1.0.0-rc1 < 1.0.0`).
public struct SemanticVersion: Equatable, Hashable, Comparable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease?.isEmpty == true ? nil : prerelease
    }

    public init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutV = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
        let parts = withoutV.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = parts[0].split(separator: ".")
        guard core.count >= 2 && core.count <= 3,
              let major = Int(core[0]),
              let minor = Int(core[1]) else {
            return nil
        }
        let patch = core.count == 3 ? (Int(core[2]) ?? -1) : 0
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        let prerelease = parts.count == 2 ? String(parts[1]) : nil
        self.init(major: major, minor: minor, patch: patch, prerelease: prerelease)
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (.some, nil): return true   // 1.0.0-rc1 < 1.0.0
        case (nil, .some): return false  // 1.0.0 > 1.0.0-rc1
        case (.some(let l), .some(let r)):
            return l.localizedStandardCompare(r) == .orderedAscending
        }
    }
}

public struct AppUpdateRelease: Identifiable, Equatable, Sendable {
    public var id: String { "\(version)-\(buildNumber)" }
    public let title: String
    public let version: SemanticVersion
    public let buildNumber: Int
    public let minimumMacOSVersion: SemanticVersion?
    public let releaseNotes: String
    public let downloadURL: URL
    public let expectedLength: Int64
    public let expectedSHA256: String?
    public let edSignature: String?
    public let publishedAt: String?

    public var isCryptographicallySigned: Bool {
        guard let edSignature else { return false }
        return !edSignature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public init(
        title: String,
        version: SemanticVersion,
        buildNumber: Int,
        minimumMacOSVersion: SemanticVersion?,
        releaseNotes: String,
        downloadURL: URL,
        expectedLength: Int64,
        expectedSHA256: String?,
        edSignature: String?,
        publishedAt: String?
    ) {
        self.title = title
        self.version = version
        self.buildNumber = buildNumber
        self.minimumMacOSVersion = minimumMacOSVersion
        self.releaseNotes = releaseNotes
        self.downloadURL = downloadURL
        self.expectedLength = expectedLength
        self.expectedSHA256 = expectedSHA256
        self.edSignature = edSignature
        self.publishedAt = publishedAt
    }
}

public enum UpdateError: LocalizedError, Equatable, Sendable {
    case insecureFeedURL(String)
    case invalidFeedXML(String)
    case missingChecksumOrSignature
    case downloadFailed(String)
    case downloadCancelled
    case fileSizeMismatch(expected: Int64, actual: Int64)
    case checksumMismatch(expected: String, actual: String)
    case unsupportedMacOSVersion(required: String)

    public var errorDescription: String? {
        switch self {
        case .insecureFeedURL(let url):
            return "Blocked insecure update URL (\(url)). HTTPS is required for remote update feeds."
        case .invalidFeedXML(let detail):
            return "Invalid Sparkle appcast feed: \(detail)"
        case .missingChecksumOrSignature:
            return "Update metadata is missing a SHA-256 checksum or EdDSA signature and cannot be verified."
        case .downloadFailed(let detail):
            return "Update download failed: \(detail)"
        case .downloadCancelled:
            return "Update download was cancelled."
        case .fileSizeMismatch(let expected, let actual):
            return "Downloaded update size (\(actual) bytes) did not match expected size (\(expected) bytes) and was discarded."
        case .checksumMismatch:
            return "Downloaded update failed SHA-256 integrity verification and was discarded."
        case .unsupportedMacOSVersion(let required):
            return "This update requires macOS \(required) or newer."
        }
    }
}

/// Parses standard Sparkle 2 Appcast RSS/XML feeds into `AppUpdateRelease` records.
public final class AppcastParser: NSObject, XMLParserDelegate {
    private var releases: [AppUpdateRelease] = []
    private var sawChannel = false
    private var inItem = false
    private var currentElement = ""
    private var currentText = ""

    private var itemTitle = ""
    private var itemDescription = ""
    private var itemPubDate: String?
    private var itemMinOS: String?
    private var itemSHA256: String?
    private var enclosureURL: String?
    private var enclosureShortVersion: String?
    private var enclosureBuild: String?
    private var enclosureLength: Int64 = 0
    private var enclosureEdSignature: String?
    private var parseFailure: String?

    public static func parse(data: Data) throws -> [AppUpdateRelease] {
        let delegate = AppcastParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            let reason = delegate.parseFailure ?? parser.parserError?.localizedDescription ?? "Unknown XML error"
            throw UpdateError.invalidFeedXML(reason)
        }
        guard delegate.sawChannel else {
            throw UpdateError.invalidFeedXML("Missing <channel> element in appcast XML.")
        }
        return delegate.releases.sorted(by: { $0.version > $1.version })
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        currentText = ""

        if elementName == "channel" {
            sawChannel = true
        } else if elementName == "item" {
            inItem = true
            itemTitle = ""
            itemDescription = ""
            itemPubDate = nil
            itemMinOS = nil
            itemSHA256 = nil
            enclosureURL = nil
            enclosureShortVersion = nil
            enclosureBuild = nil
            enclosureLength = 0
            enclosureEdSignature = nil
        } else if inItem && elementName == "enclosure" {
            enclosureURL = attributeDict["url"]
            enclosureShortVersion = attributeDict["sparkle:shortVersionString"] ?? attributeDict["shortVersionString"]
            enclosureBuild = attributeDict["sparkle:version"] ?? attributeDict["version"]
            enclosureLength = Int64(attributeDict["length"] ?? "0") ?? 0
            enclosureEdSignature = attributeDict["sparkle:edSignature"] ?? attributeDict["edSignature"]
            if let sha = attributeDict["teledrive:sha256"] ?? attributeDict["sha256"] {
                itemSHA256 = sha
            }
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText.append(string)
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inItem else { return }
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "title":
            itemTitle = trimmed
        case "description":
            itemDescription = trimmed
        case "pubDate":
            itemPubDate = trimmed
        case "sparkle:minimumSystemVersion", "minimumSystemVersion":
            itemMinOS = trimmed
        case "teledrive:sha256", "sha256":
            if !trimmed.isEmpty { itemSHA256 = trimmed }
        case "sparkle:shortVersionString":
            if enclosureShortVersion == nil { enclosureShortVersion = trimmed }
        case "sparkle:version":
            if enclosureBuild == nil { enclosureBuild = trimmed }
        case "item":
            inItem = false
            if let urlStr = enclosureURL,
               let url = URL(string: urlStr),
               let versionStr = enclosureShortVersion,
               let version = SemanticVersion(parsing: versionStr) {
                let build = Int(enclosureBuild ?? "0") ?? 0
                let minOS = itemMinOS.flatMap { SemanticVersion(parsing: $0) }
                releases.append(
                    AppUpdateRelease(
                        title: itemTitle.isEmpty ? "TeleDrive \(version)" : itemTitle,
                        version: version,
                        buildNumber: build,
                        minimumMacOSVersion: minOS,
                        releaseNotes: itemDescription,
                        downloadURL: url,
                        expectedLength: enclosureLength,
                        expectedSHA256: itemSHA256,
                        edSignature: enclosureEdSignature,
                        publishedAt: itemPubDate
                    )
                )
            }
        default:
            break
        }
        currentText = ""
    }

    public func parser(_ parser: XMLParser, parseErrorOccurred parseError: Swift.Error) {
        parseFailure = parseError.localizedDescription
    }
}
