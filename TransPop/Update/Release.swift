import Foundation

/// A published release: what a check finds and what Update Now installs.
nonisolated struct Release: Codable, Equatable, Sendable {
    let version: AppVersion
    /// The release page on GitHub (release notes, manual download).
    let pageURL: URL
    let diskImageURL: URL
    /// The disk image's size in bytes, as GitHub lists it; the download must match.
    let diskImageSize: Int64
    /// Running versions below this one should treat the update as important: the menu bar icon shows an
    /// arrow until the menu opens (see `ReleaseParser.importantBelow(in:)`). Nil for an ordinary release,
    /// and for a release stored by a version that didn't read it.
    var importantBelow: AppVersion? = nil

    static let repository = "huynguyen-swe/trans-pop"
    static let diskImageName = "TransPop.dmg"
    static let latestAPIURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// Where users download by hand when the app can't update itself.
    static let latestPageURL = URL(string: "https://github.com/\(repository)/releases/latest")!
}

/// Why a check found nothing to show. Never treated as "an update is available".
nonisolated enum UpdateCheckError: Error, Equatable, Sendable {
    case offline
    case httpStatus(Int)
    /// Not JSON, no tag, a draft or pre-release, or a tag that isn't a version.
    case unreadable
    /// The release has no `TransPop.dmg`.
    case noDiskImage
    case other(String)

    /// For "Couldn't check for updates (‹reason›)."
    var reason: String {
        switch self {
        case .offline: "you're offline"
        case .httpStatus(403), .httpStatus(429): "GitHub is limiting requests; try again later"
        case .httpStatus(404): "no release found"
        case .httpStatus(let code): "GitHub answered HTTP \(code)"
        case .unreadable: "unexpected answer from GitHub"
        case .noDiskImage: "the latest release has no \(Release.diskImageName)"
        case .other(let text): text
        }
    }
}

/// Reads GitHub's "latest release" answer.
nonisolated enum ReleaseParser {
    private struct GitHubRelease: Decodable {
        let tag_name: String?
        let html_url: String?
        let draft: Bool?
        let prerelease: Bool?
        let body: String?
        let assets: [Asset]?
    }

    private struct Asset: Decodable {
        let name: String?
        let browser_download_url: String?
        let size: Int64?
    }

    static func parse(_ data: Data) throws(UpdateCheckError) -> Release {
        guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              release.draft != true, release.prerelease != true,
              let tag = release.tag_name, let version = AppVersion(tag),
              let page = release.html_url.flatMap(URL.init(string:)), page.scheme == "https" else {
            throw .unreadable
        }
        guard let asset = release.assets?.first(where: { $0.name == Release.diskImageName }),
              let url = asset.browser_download_url.flatMap(URL.init(string:)), url.scheme == "https",
              let size = asset.size, size > 0 else {
            throw .noDiskImage
        }
        return Release(version: version, pageURL: page, diskImageURL: url, diskImageSize: size,
                       importantBelow: importantBelow(in: release.body))
    }

    /// The hidden line in the release notes that marks a release important:
    /// `<!-- transpop-important-below: 1.1 -->` means running versions below 1.1 should update. GitHub
    /// doesn't render the comment. Later releases copy the line, so a version that missed the important
    /// release still sees the mark on a newer one. With several lines the highest version wins; a missing
    /// or malformed line means not important.
    static func importantBelow(in body: String?) -> AppVersion? {
        guard let body, body.contains("transpop-important-below") else { return nil }
        return body.matches(of: /<!--\s*transpop-important-below:\s*(\S+?)\s*-->/)
            .compactMap { AppVersion(String($0.output.1)) }
            .max()
    }
}

/// Finds the latest release.
protocol ReleaseFetching: Sendable {
    func latestRelease() async throws(UpdateCheckError) -> Release
}

/// Asks GitHub's API, without a token. GitHub sees the IP and the `User-Agent` (app version), nothing else.
nonisolated struct GitHubReleaseFetcher: ReleaseFetching {
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static var userAgent: String { "TransPop/\(AppVersion.current)" }

    func latestRelease() async throws(UpdateCheckError) -> Release {
        var request = URLRequest(url: Release.latestAPIURL)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw .offline
        } catch {
            throw .other(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw .unreadable }
        guard http.statusCode == 200 else { throw .httpStatus(http.statusCode) }
        return try ReleaseParser.parse(data)
    }
}
