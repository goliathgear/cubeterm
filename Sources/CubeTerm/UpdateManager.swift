import AppKit
import Sparkle

@MainActor
final class UpdateManager: NSObject, SPUUpdaterDelegate {
    private static let feedKey = "CubeTermUpdateFeedURL"
    static let publicFeed = "https://goliathgear.github.io/cubeterm/appcast.xml"
    private let defaults: UserDefaults
    private var controller: SPUStandardUpdaterController?
    private(set) var feed: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        feed = Self.validatedURL(defaults.string(forKey: Self.feedKey) ?? Self.publicFeed)
        super.init()
    }

    static func validatedURL(_ value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443) else { return nil }
        return parts.url
    }

    var checksAutomatically: Bool {
        controller?.updater.automaticallyChecksForUpdates
            ?? defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true
    }

    var installsAutomatically: Bool {
        controller?.updater.automaticallyDownloadsUpdates ?? defaults.bool(forKey: "SUAutomaticallyUpdate")
    }

    // Without a feed, do not start Sparkle, contact a server or prompt for permissions.
    func startIfConfigured() {
        guard feed != nil, controller == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self,
                                                      userDriverDelegate: nil)
        self.controller = controller
        controller.startUpdater()
    }

    func configure(url: URL?, check: Bool, install: Bool) {
        let changed = feed != url
        feed = url
        // An explicitly blank address keeps updates disabled across launches.
        if changed { defaults.set(url?.absoluteString ?? "", forKey: Self.feedKey) }
        startIfConfigured()
        guard let updater = controller?.updater else { return }
        let enabled = url != nil && check
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = enabled && install
        if changed && enabled { updater.resetUpdateCycleAfterShortDelay() }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { feed?.absoluteString }

    func checkForUpdates() {
        guard let updater = controller?.updater, updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }
}
