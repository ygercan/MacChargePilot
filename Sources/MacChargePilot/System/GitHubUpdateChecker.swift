import Combine
import Foundation
import MacChargePilotCore

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(latest: String, url: URL)
    case failed(String)
}

/// Rate-limit-free update checker using a `HEAD` redirect check against GitHub's `/releases/latest` URL.
@MainActor
final class GitHubUpdateChecker: ObservableObject {
    static let repositorySlug = "ygercan/MacChargePilot"
    static let releasesPageURL = URL(string: "https://github.com/\(repositorySlug)/releases/latest")!
    static let repositoryURL = URL(string: "https://github.com/\(repositorySlug)")!
    static let lastCheckStorageKey = "com.ygercan.macchargepilot.lastUpdateCheck"

    @Published private(set) var state: UpdateCheckState = .idle

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var lastCheckedAt: Date? {
        get { userDefaults.object(forKey: Self.lastCheckStorageKey) as? Date }
        set {
            if let newValue {
                userDefaults.set(newValue, forKey: Self.lastCheckStorageKey)
            } else {
                userDefaults.removeObject(forKey: Self.lastCheckStorageKey)
            }
        }
    }

    private final class RedirectStopperDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    func performAutomaticCheckIfNeeded(isEnabled: Bool) {
        guard UpdateCheckScheduler.shouldRunAutomaticCheck(
            isEnabled: isEnabled,
            lastCheckedAt: lastCheckedAt
        ) else {
            return
        }
        checkForUpdates(isAutomatic: true)
    }

    func checkForUpdates(isAutomatic: Bool = false) {
        guard state != .checking else { return }
        if !isAutomatic {
            state = .checking
        }

        let currentString = currentVersionString
        let requestURL = Self.releasesPageURL

        Task {
            do {
                var request = URLRequest(url: requestURL)
                request.httpMethod = "HEAD"
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("MacChargePilot/\(currentString)", forHTTPHeaderField: "User-Agent")
                request.timeoutInterval = 10

                let delegate = RedirectStopperDelegate()
                let (_, response) = try await URLSession.shared.data(for: request, delegate: delegate)
                guard let httpResponse = response as? HTTPURLResponse else {
                    if !isAutomatic { state = .failed(L10n.tr("update.err.unexpected")) }
                    return
                }

                let resolvedURL: URL?
                if (300...399).contains(httpResponse.statusCode),
                   let location = httpResponse.value(forHTTPHeaderField: "Location") {
                    resolvedURL = URL(string: location, relativeTo: Self.releasesPageURL)?.absoluteURL
                } else if (200...299).contains(httpResponse.statusCode) {
                    resolvedURL = httpResponse.url
                } else if httpResponse.statusCode == 404 {
                    lastCheckedAt = Date()
                    state = isAutomatic ? .idle : .upToDate(current: currentString)
                    return
                } else if httpResponse.statusCode == 403 || httpResponse.statusCode == 429 {
                    if !isAutomatic { state = .failed(L10n.tr("update.err.rate_limited")) }
                    return
                } else {
                    if !isAutomatic { state = .failed(L10n.fmt("update.err.http_status", httpResponse.statusCode)) }
                    return
                }

                guard let resolvedURL else {
                    if !isAutomatic { state = .failed(L10n.tr("update.err.no_latest")) }
                    return
                }

                if let tag = GitHubReleaseURLParser.extractTag(from: resolvedURL) {
                    guard let latestVersion = SemanticVersion(string: tag),
                          let currentVersion = SemanticVersion(string: currentString)
                    else {
                        if !isAutomatic { state = .failed(L10n.tr("update.err.parse_version")) }
                        return
                    }

                    lastCheckedAt = Date()
                    if latestVersion > currentVersion {
                        state = .updateAvailable(latest: latestVersion.description, url: resolvedURL)
                    } else {
                        state = isAutomatic ? .idle : .upToDate(current: currentString)
                    }
                } else if GitHubReleaseURLParser.isReleasesIndexURL(resolvedURL) {
                    lastCheckedAt = Date()
                    state = isAutomatic ? .idle : .upToDate(current: currentString)
                } else {
                    if !isAutomatic { state = .failed(L10n.tr("update.err.no_latest")) }
                }
            } catch {
                if !isAutomatic { state = .failed(L10n.tr("update.err.network")) }
            }
        }
    }

    func clearStatus() {
        if state != .checking {
            state = .idle
        }
    }
}
