import Foundation
import SwiftUI

final class URLRouter {
    private let appState: AppState
    private let urlOpener: URLOpenerProtocol

    init(appState: AppState, urlOpener: URLOpenerProtocol = URLOpener()) {
        self.appState = appState
        self.urlOpener = urlOpener
    }

    /// Pure routing logic: returns a `RoutingResult` if a match is found, or `nil` if the UI picker should be shown.
    func routeURL(_ url: URL, previousApp: FocusAppInfo?) async -> RoutingResult? {
        var cleanedURL = url
        var expandedURL: URL?

        if self.appState.config.stripTrackingAttributes ?? false {
            cleanedURL = URLCleaner.removeTrackingAttributes(url: cleanedURL)
        }

        do {
            if self.appState.config.expandShortenURLs ?? false {
                expandedURL = try await URLCleaner.resolveURL(cleanedURL)
                cleanedURL = expandedURL ?? cleanedURL

                if self.appState.config.stripTrackingAttributes ?? false {
                    cleanedURL = URLCleaner.removeTrackingAttributes(url: cleanedURL)
                }
            }
        } catch {
            Log.shared.log("resolveURL error: \(error)", level: .error)
        }

        let availableBrowsers = appState.browsers.availableBrowsers

        if availableBrowsers.count == 1 && appState.config.useOnlyRunningBrowsers ?? false {
            return RoutingResult(
                browsers: availableBrowsers,
                ruleType: .onlyRunning,
                cleanedURL: cleanedURL,
                expandedURL: expandedURL,
                sourceApp: nil
            )
        }

        if let source = previousApp?.name {
            let matches = availableBrowsers.filter { $0.apps?.contains(source) == true }
            if !matches.isEmpty {
                return RoutingResult(browsers: matches, ruleType: .sourceApp, cleanedURL: cleanedURL,
                                     expandedURL: expandedURL, sourceApp: source)
            }
        }

        let address = cleanedURL.absoluteString.lowercased()
        let domainMatches = availableBrowsers.compactMap { browser -> (Browser, Int)? in
            let length = browser.domains?.filter { address.contains($0.lowercased()) }.map(\.count).max()
            return length.map { (browser, $0) }
        }
        if let longest = domainMatches.map({ $0.1 }).max() {
            let matches = domainMatches.filter { $0.1 == longest }.map { $0.0 }
            return RoutingResult(browsers: matches, ruleType: .domain, cleanedURL: cleanedURL,
                                 expandedURL: expandedURL, sourceApp: nil)
        }

        // Default browser
        if let defaultBrowser = availableBrowsers.first(where: { $0.default ?? false }) {
            return RoutingResult(
                browsers: [defaultBrowser],
                ruleType: .default,
                cleanedURL: cleanedURL,
                expandedURL: expandedURL,
                sourceApp: nil
            )
        }

        // Pinned browser
        if let pinningSeconds = appState.config.pinningSeconds,
            let pinnedBrowserId = Storage.shared.pinnedBrowserId ?? Storage.shared.pinnedBrowser,
            let lastPinnedTime = Storage.shared.lastPinnedTime,
            Date().timeIntervalSince(lastPinnedTime) < TimeInterval(pinningSeconds),
            let browser = availableBrowsers.first(where: { $0.id == pinnedBrowserId || $0.name == pinnedBrowserId })
        {
            return RoutingResult(
                browsers: [browser],
                ruleType: .pinned,
                cleanedURL: cleanedURL,
                expandedURL: expandedURL,
                sourceApp: nil
            )
        }

        return nil
    }

    @MainActor
    func openURL(_ url: URL, previousApp: FocusAppInfo?) async {
        let result = await routeURL(url, previousApp: previousApp)
        guard !Task.isCancelled else { return }
        if let result, result.browsers.count == 1, let browser = result.browsers.first {
            urlOpener.open(url: result.cleanedURL, with: browser)
        } else {
            appState.pickerBrowsers = result?.browsers ?? appState.browsers.availableBrowsers
            appState.url = result?.cleanedURL ?? url
            WindowManager.shared.centerWindow()
        }
    }
}
