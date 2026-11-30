import Combine
import Foundation

private struct ReleaseVersion: Comparable {
    let components: [Int]

    init?(_ tag: String) {
        let value = tag.hasPrefix("v") ? tag.dropFirst() : tag[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
                  part.count == 1 || part.first != "0", let number = Int(part) else { return nil }
            numbers.append(number)
        }
        components = numbers.count == 2 ? numbers + [0] : numbers
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}

enum AppUpdateStatus: Equatable {
    case idle, checking, current, unpublished, failed
    case available(tag: String)

    var releasePage: URL? {
        guard case let .available(tag) = self, ReleaseVersion(tag) != nil else { return nil }
        return URL(string: "https://github.com/ababdotai/Laundry/releases/tag/")?.appendingPathComponent(tag)
    }
}

struct AppReleaseFeed {
    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    static func latest(for installed: String, session: URLSession) async throws -> AppUpdateStatus {
        guard let local = ReleaseVersion(installed) else { throw URLError(.cannotParseResponse) }
        var newest: (version: ReleaseVersion, tag: String)?
        var page = 1
        while true {
            let url = URL(string: "https://api.github.com/repos/ababdotai/Laundry/releases?per_page=30&page=\(page)")!
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let releases = try JSONDecoder().decode([Release].self, from: data)
            for release in releases where !release.draft && !release.prerelease {
                guard let version = ReleaseVersion(release.tag_name) else { continue }
                if newest.map({ version > $0.version }) ?? true {
                    newest = (version, release.tag_name)
                }
            }
            guard http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true else { break }
            page += 1
        }
        guard let newest else { return .unpublished }
        return newest.version > local ? .available(tag: newest.tag) : .current
    }
}

@MainActor
final class AppUpdates: ObservableObject {
    let installed: String
    @Published private(set) var status: AppUpdateStatus = .idle
    private var lastAttempt: Date?
    private let session: URLSession

    nonisolated init(installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
         session: URLSession? = nil) {
        self.installed = installed
        if let session { self.session = session }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: config)
        }
    }

    func check(force: Bool = false, now: Date = Date()) async {
        guard status != .checking else { return }
        if !force, let lastAttempt, (0..<(8 * 3600)).contains(now.timeIntervalSince(lastAttempt)) { return }
        lastAttempt = now
        let previous = status
        status = .checking
        do { status = try await AppReleaseFeed.latest(for: installed, session: session) }
        catch { status = previous.releasePage == nil ? .failed : previous }
    }
}
