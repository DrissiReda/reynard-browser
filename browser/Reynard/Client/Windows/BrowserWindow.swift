//
//  BrowserWindow.swift
//  Reynard
//
//  Created by Minh Ton on 24/11/26.
//

import UIKit

final class BrowserWindow {
    let window: UIWindow
    private let rootViewController: BrowserViewController
    
    var browser: BrowserViewController {
        return rootViewController.contentBrowserViewController
    }
    
    /// A web app window (home screen web clip) passes its id and start URL and gets no startup.
    /// Its single tab is not persisted.
    init(windowScene: UIWindowScene, startup: TabStartup?, webAppID: String? = nil, startURL: URL? = nil) {
        rootViewController = BrowserViewController(startup: startup, webAppID: webAppID, startURL: startURL)
        rootViewController.sessionManager.setApplicationForeground(windowScene.activationState != .background)
        
        let window = InteractionTrackingWindow(windowScene: windowScene)
        window.overrideUserInterfaceStyle = AppAppearanceController.userInterfaceStyle(for: Prefs.AppearanceSettings.appAppearance)
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        self.window = window
        
        window.onUserInteraction = { [weak self] in
            guard let self else {
                return
            }
            BrowserWindowManager.shared.activate(self)
        }
    }
    
    // MARK: - Scene Lifecycle
    
    func sceneDidBecomeActive() {
        rootViewController.screenOrientationController.start()
        WebNotificationController.shared.start()
        browser.sessionManager.applicationDidBecomeActive()
        browser.tabManager.applicationDidBecomeActive()
    }
    
    func sceneWillResignActive() {
        rootViewController.screenOrientationController.stop()
        browser.sessionManager.applicationWillResignActive()
    }
    
    func setForeground(_ isForeground: Bool) {
        browser.sessionManager.setApplicationForeground(isForeground)
    }
    
    func interfaceOrientationDidChange(to interfaceOrientation: UIInterfaceOrientation) {
        rootViewController.screenOrientationController.screenOrientationChanged(to: interfaceOrientation)
    }
    
    func openExternalInput(_ input: String) {
        DispatchQueue.main.async { [self] in
            rootViewController.loadViewIfNeeded()
            rootViewController.sidebarCoordinator.loadContentIfNeeded()
            rootViewController.sidebarCoordinator.openExternalInput(input)
        }
    }
    
    func openWebApp(_ url: URL) {
        DispatchQueue.main.async { [self] in
            rootViewController.loadViewIfNeeded()
            rootViewController.sidebarCoordinator.loadContentIfNeeded()
            browser.openWebApp(url)
        }
    }
}

private final class InteractionTrackingWindow: UIWindow {
    var onUserInteraction: (() -> Void)?
    
    override func sendEvent(_ event: UIEvent) {
        let beginsTouch = event.allTouches?.contains { $0.phase == .began } == true
        if beginsTouch || event.type == .presses {
            onUserInteraction?()
        }
        super.sendEvent(event)
    }
}
