//
//  SceneDelegate.swift
//  Reynard
//
//  Created by Minh Ton on 1/2/26.
//

import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let webAppPrefix = "sceneID:com.apple.webapp-"

    var window: UIWindow?
    private var browserWindow: BrowserWindow?
    private var webAppLaunchPending = false
    private var isWebAppScene = false

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = (scene as? UIWindowScene) else { return }

        let clipID = String(session.persistentIdentifier.dropFirst(Self.webAppPrefix.count))
        let launchURL = connectionOptions.urlContexts
            .compactMap { resolvedBrowserURL(from: $0.url) }
            .first { $0.scheme?.lowercased() == "https" }
        // A web app window SpringBoard kept after its web app info is gone (app reinstalled, data
        // cleared) has nothing to show, so it opens as a browser window.
        let browserWindow: BrowserWindow
        if session.persistentIdentifier.hasPrefix(Self.webAppPrefix), WebApps.info(clipID).url != nil || launchURL != nil {
            isWebAppScene = true
            // iOS may also connect or reconnect a web app window for an unrelated link. The window
            // still starts on its own page, and the link goes to the browser.
            let startURL = WebApps.info(clipID).url ?? launchURL
            if let launchURL, let startURL, WebApps.normalize(launchURL) != WebApps.normalize(startURL) {
                DispatchQueue.main.async { self.forwardToBrowser(launchURL) }
            }
            browserWindow = BrowserWindowManager.shared.connectWebApp(windowScene, webAppID: clipID, startURL: startURL)
        } else {
            let draggedTabID = connectionOptions.userActivities.lazy.compactMap(\.draggedTabID).first
            browserWindow = BrowserWindowManager.shared.connect(windowScene, draggedTabID: draggedTabID)
        }
        window = browserWindow.window
        self.browserWindow = browserWindow

        if !isWebAppScene {
            handleIncomingURLContexts(connectionOptions.urlContexts)
            // A link a web app window passed on (see forwardToBrowser).
            if let url = connectionOptions.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb })?.webpageURL {
                handleIncomingURL(url)
            }
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard !isWebAppScene, userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return }
        handleIncomingURL(url)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        handleIncomingURLContexts(URLContexts)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        guard let browserWindow else {
            return
        }

        BrowserWindowManager.shared.disconnect(browserWindow)
        self.browserWindow = nil
        window = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        guard let browserWindow else {
            return
        }

        BrowserWindowManager.shared.activate(browserWindow)
        browserWindow.sceneDidBecomeActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        browserWindow?.sceneWillResignActive()
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate previousCoordinateSpace: UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        browserWindow?.interfaceOrientationDidChange(to: windowScene.interfaceOrientation)
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        browserWindow?.setForeground(true)
        // Opened from Reynard's own icon, so go back to the browser. A web clip
        // launch re-enters web app mode in scene(_:openURLContexts:).
        if !webAppLaunchPending && !isWebAppScene {
            browserWindow?.browser.isStandalone = false
        }
        webAppLaunchPending = false
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        browserWindow?.setForeground(false)
    }

    private func handleIncomingURLContexts(_ urlContexts: Set<UIOpenURLContext>) {
        guard let incomingURL = urlContexts.first?.url else {
            return
        }
        if isWebAppScene {
            // NSUserActivity.webpageURL only takes http and https.
            guard let url = resolvedBrowserURL(from: incomingURL),
                  ["http", "https"].contains(url.scheme?.lowercased()),
                  let browser = browserWindow?.browser else { return }
            // iOS hands a link to the last active Reynard window, which may be a web app.
            // Only the web app's own launch stays here; anything else goes to the browser.
            if browser.webAppOwns(url) {
                browser.loadInWebApp(url)
            } else {
                forwardToBrowser(url)
            }
            return
        }
        handleIncomingURL(incomingURL)
    }

    private func handleIncomingURL(_ incomingURL: URL) {
        guard let input = browserInput(from: incomingURL) else {
            return
        }

        if let url = URL(string: input), WebApps.contains(url) {
            webAppLaunchPending = true
            browserWindow?.openWebApp(url)
        } else {
            browserWindow?.openExternalInput(input)
        }
    }

    /// Opens a link in the browser window, creating one when only web app windows are open.
    /// iPhone cannot activate another scene (UISceneErrorDomain 0, "does not support multiple
    /// scenes"), so on iPhone Redval Tweaks routes outside links to the browser window in SpringBoard. A
    /// link that still reaches a web app window loads in it rather than being dropped.
    private func forwardToBrowser(_ url: URL) {
        let browserSession = UIApplication.shared.openSessions.first {
            !$0.persistentIdentifier.hasPrefix(Self.webAppPrefix) && $0.role == .windowApplication
        }
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = url
        UIApplication.shared.requestSceneSessionActivation(browserSession, userActivity: activity, options: nil) { [weak self] _ in
            DispatchQueue.main.async {
                self?.browserWindow?.browser.loadInWebApp(url)
            }
        }
    }

    private func resolvedBrowserURL(from incomingURL: URL) -> URL? {
        browserInput(from: incomingURL).flatMap(URL.init(string:))
    }

    private func browserInput(from incomingURL: URL) -> String? {
        guard let scheme = incomingURL.scheme?.lowercased() else {
            return nil
        }

        if scheme == "http" || scheme == "https" {
            return incomingURL.absoluteString
        }

        guard scheme == "reynard",
              let components = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false),
              let input = components.queryItems?.first(where: { $0.name == "url" })?.value else {
            return nil
        }
        
        return input
    }
}
