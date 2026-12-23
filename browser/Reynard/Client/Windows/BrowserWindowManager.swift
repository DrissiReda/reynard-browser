//
//  BrowserWindowManager.swift
//  Reynard
//
//  Created by Minh Ton on 24/11/26.
//

import UIKit

final class BrowserWindowManager {
    static let shared = BrowserWindowManager()
    
    private let tabStore = TabManagementStore.shared
    private var windows: [BrowserWindow] = []
    
    var browsers: [BrowserViewController] {
        return windows.map(\.browser)
    }
    
    private init() {
        if !UIApplication.shared.supportsMultipleScenes {
            tabStore.mergeAllWindows()
        }
        removeDiscardedWindows()
        
        NotificationCenter.default.addObserver(
            forName: .sceneSessionsDidDiscard,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.removeDiscardedWindows()
        }
        
        NotificationCenter.default.addObserver(
            forName: .criticalMemoryPressureDidReceive,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.browsers.forEach { $0.tabManager.suspendInactiveTabs() }
        }
    }
    
    // MARK: - Window Lifecycle
    
    /// Connects a home screen web app window, with its own cookies and one unpersisted tab. It is
    /// registered like any window, so AddonEventRouter shows its extension UI (Bitwarden, passkeys) in it.
    func connectWebApp(_ windowScene: UIWindowScene, webAppID: String, startURL: URL?) -> BrowserWindow {
        let window = BrowserWindow(windowScene: windowScene, startup: nil, webAppID: webAppID, startURL: startURL)
        windows.append(window)
        return window
    }
    
    func connect(_ windowScene: UIWindowScene, draggedTabID: UUID?) -> BrowserWindow {
        let sceneID = windowScene.session.persistentIdentifier
        let startup: TabStartup
        if let draggedTabID,
           let transfer = detachTab(withID: draggedTabID, from: browsers) {
            startup = TabStartup(windowID: tabStore.createWindow(sceneID: sceneID), transfer: transfer)
        } else {
            startup = TabStartup(windowID: tabStore.windowID(forSceneID: sceneID), transfer: nil)
        }
        
        let window = BrowserWindow(windowScene: windowScene, startup: startup)
        windows.append(window)
        return window
    }
    
    func activate(_ window: BrowserWindow) {
        guard let index = windows.firstIndex(where: { $0 === window }) else {
            return
        }
        windows.insert(windows.remove(at: index), at: 0)
    }
    
    func disconnect(_ window: BrowserWindow) {
        windows.removeAll { $0 === window }
        window.browser.tabManager.discardAllTabs()
    }
    
    /// Web app windows keep no tabs in the store, so they never count as a live browser window.
    private func browserSceneIDs(_ sessions: some Sequence<UISceneSession>) -> Set<String> {
        Set(sessions.map(\.persistentIdentifier).filter { !$0.hasPrefix("sceneID:com.apple.webapp-") })
    }
    
    private func removeDiscardedWindows() {
        tabStore.removeWindows(
            notMatchingSceneIDs: browserSceneIDs(UIApplication.shared.openSessions),
            supportsMultipleScenes: UIApplication.shared.supportsMultipleScenes
        )
    }
    
    // MARK: - Tabs
    
    func removeAllTabs() {
        for browser in browsers where browser.webAppID == nil {
            browser.tabManager.removeAllTabs(mode: .regular)
            browser.tabManager.removeAllTabs(mode: .private)
            browser.tabManager.createTab(selecting: true, mode: .regular)
        }
        
        tabStore.removeWindows(
            notMatchingSceneIDs: browserSceneIDs(UIApplication.shared.connectedScenes.map(\.session)),
            supportsMultipleScenes: UIApplication.shared.supportsMultipleScenes
        )
    }
    
    func moveTab(withID tabID: UUID, to browser: BrowserViewController, at index: Int) {
        guard let transfer = detachTab(withID: tabID, from: browsers.filter { $0 !== browser }) else {
            return
        }
        
        browser.tabManager.adopt(transfer, at: index)
    }
    
    private func detachTab(withID tabID: UUID, from browsers: [BrowserViewController]) -> TabTransfer? {
        for browser in browsers {
            if let transfer = browser.tabManager.detachTab(withID: tabID) {
                return transfer
            }
        }
        return nil
    }
}
