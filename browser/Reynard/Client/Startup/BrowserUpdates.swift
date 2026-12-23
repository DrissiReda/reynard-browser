//
//  BrowserUpdates.swift
//  Reynard
//
//  Created by Minh Ton on 21/4/26.
//

import Foundation

final class BrowserUpdates: NSObject {
    static let shared = BrowserUpdates()
    
    private(set) var hasUpdate: Bool = false
    private(set) var isUnsupported: Bool = false
    private(set) var latestVersion: String = ""
    private(set) var updateEntry: [String: Any]?
    private(set) var sourceData: Data?
    var cachedReleaseNotes: NSAttributedString?
    var needsOutdatedVersionAlert = false
    
    var installedThroughTrollStore: Bool {
        let containerPath = Bundle.main.bundlePath + "/.."
        let hasTrollStoreMarker = access(containerPath + "/_TrollStore", F_OK) == 0
        let hasTrollStoreLiteMarker = access(containerPath + "/_TrollStoreLite", F_OK) == 0
        return hasTrollStoreMarker || hasTrollStoreLiteMarker
    }
    
    var isJailbreakBuild: Bool {
        let markerPath = Bundle.main.bundlePath + "/jb_ptrace_jit"
        return access(markerPath, F_OK) == 0
    }
    
    private var versionListKey: String {
        if isJailbreakBuild {
            return "jailbroken"
        }
        return installedThroughTrollStore ? "trollstore" : "versions"
    }
    
    private static let versionListKeys = ["versions", "trollstore", "jailbroken"]
    
    // Redval builds are published to the "reynard releases" public share on cloud.redval.ovh.
    // UserDefaults "ReynardUpdateFeedURL" overrides it. The simulator smoke test points it at a test feed.
    private static let defaultSourceURL = "https://cloud.redval.ovh/public/api/resources/download?hash=x_HIVsLpIMmmqBWkOySahA&file=/source.json"
    private static var sourceURL: String {
        UserDefaults.standard.string(forKey: "ReynardUpdateFeedURL") ?? defaultSourceURL
    }
    private override init() {
        super.init()
        
        // Delete update packages from a previous install. Older builds kept them in Documents,
        // current builds in the temporary directory.
        let fileManager = FileManager.default
        let folders = [fileManager.temporaryDirectory] + fileManager.urls(for: .documentDirectory, in: .userDomainMask)
        for folder in folders {
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where ["Reynard.ipa", "Reynard-TrollStore.tipa", "Reynard-Jailbroken.ipa"].contains(where: name.hasSuffix) {
                try? fileManager.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        
        fetchUpdates()
    }
    
    private func fetchUpdates() {
        DispatchQueue.global(qos: .background).async {
            guard let url = URL(string: Self.sourceURL),
                  let data = try? Data(contentsOf: url) else { return }
            
            // Settings reads it on the main thread.
            DispatchQueue.main.async { self.sourceData = data }
            
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let apps = json["apps"] as? [[String: Any]],
                  let firstApp = apps.first,
                  let versions = firstApp[self.versionListKey] as? [[String: Any]] else { return }
            
            let currentVersionStr = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            
            let allVersions = Self.versionListKeys.flatMap { firstApp[$0] as? [[String: Any]] ?? [] }
            let newerReleaseDates = allVersions
                .filter { Self.isUpdate($0, over: currentVersionStr) }
                .compactMap(Self.releaseDate)
            guard let firstNewerReleaseDate = newerReleaseDates.min() else { return }
            let isOutdated = Self.hasElapsed(months: 2, since: firstNewerReleaseDate)
            
            let updateEntries = versions.filter { entry in
                return Self.isUpdate(entry, over: currentVersionStr) && Self.isSupportedOnDevice(entry)
            }
            let updateEntry = updateEntries.max { entry, otherEntry in
                let version = entry["version"] as? String ?? ""
                let otherVersion = otherEntry["version"] as? String ?? ""
                return Self.isVersion(otherVersion, greaterThan: version)
            }
            
            if let updateEntry,
               let updateVersionStr = updateEntry["version"] as? String {
                DispatchQueue.main.async {
                    self.hasUpdate = true
                    self.latestVersion = updateVersionStr
                    self.updateEntry = updateEntry
                    self.needsOutdatedVersionAlert = isOutdated
                    NotificationCenter.default.post(name: .appUpdateAvailable, object: nil)
                }
                return
            }
            
            guard Self.hasElapsed(months: 1, since: firstNewerReleaseDate) else { return }
            
            DispatchQueue.main.async {
                self.isUnsupported = true
                self.needsOutdatedVersionAlert = isOutdated
                NotificationCenter.default.post(name: .appVersionUnsupported, object: nil)
            }
        }
    }
    
    private static func isUpdate(_ entry: [String: Any], over currentVersion: String) -> Bool {
        guard let version = entry["version"] as? String else {
            return false
        }
        return isVersion(version, greaterThan: currentVersion)
    }
    
    static func isSupportedOnDevice(_ entry: [String: Any]) -> Bool {
        guard let minOSVersion = entry["minOSVersion"] as? String else {
            return true
        }
        
        let systemVersion = ProcessInfo.processInfo.operatingSystemVersion
        let systemVersionStr = "\(systemVersion.majorVersion).\(systemVersion.minorVersion).\(systemVersion.patchVersion)"
        return !isVersion(minOSVersion, greaterThan: systemVersionStr)
    }
    
    private static func hasElapsed(months: Int, since date: Date) -> Bool {
        guard let expiryDate = Calendar.current.date(byAdding: .month, value: months, to: date) else {
            return false
        }
        return Date() >= expiryDate
    }
    
    private static func releaseDate(of entry: [String: Any]) -> Date? {
        guard let dateStr = entry["date"] as? String else {
            return nil
        }
        return ISO8601DateFormatter().date(from: dateStr)
    }
    
    /// "0.22.1-dev3" becomes [0, 22, 1, 3]. A version without "-devN" is a release and sorts after every devN of the same base.
    /// Every build in the feed, newest first.
    var feedVersions: [[String: Any]] {
        guard let sourceData,
              let json = try? JSONSerialization.jsonObject(with: sourceData) as? [String: Any],
              let app = (json["apps"] as? [[String: Any]])?.first,
              let versions = app[versionListKey] as? [[String: Any]] else { return [] }
        return versions
    }

    static func versionParts(_ v: String) -> [Int] {
        let pieces = v.components(separatedBy: "-dev")
        var parts = pieces[0].split(separator: ".").compactMap { Int($0) }
        while parts.count < 3 { parts.append(0) }
        parts.append(pieces.count > 1 ? (Int(pieces[1]) ?? 0) : Int.max)
        return parts
    }

    static func isVersion(_ v1: String, greaterThan v2: String) -> Bool {
        let parts1 = versionParts(v1)
        let parts2 = versionParts(v2)
        for (p1, p2) in zip(parts1, parts2) where p1 != p2 {
            return p1 > p2
        }
        return false
    }
}
