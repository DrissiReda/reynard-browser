//
//  UpdatesSettingsSection.swift
//  Reynard
//
//  Created by Minh Ton on 18/6/26.
//

import UIKit

final class UpdatesSettingsSection {
    private enum UX {
        static let releaseNotesHeightRatio: CGFloat = 0.55
        static let maximumReleaseNotesHeight: CGFloat = 320
    }
    
    enum Row: CaseIterable {
        case releaseNotes
        case updateNow
    }
    
    func rowCount(allowUpdate: Bool) -> Int {
        return displayedRows(allowUpdate: allowUpdate).count
    }
    
    var installedThroughTrollStore: Bool {
        let trollStoreMarkerPath = Bundle.main.bundlePath + "/../_TrollStore"
        return access(trollStoreMarkerPath, F_OK) == 0
    }
    
    var isJailbreakBuild: Bool {
        let markerPath = Bundle.main.bundlePath + "/jb_ptrace_jit"
        return access(markerPath, F_OK) == 0
    }
    
    private var activeUpdateTask: URLSessionDownloadTask?
    private var updateProgressObservation: NSKeyValueObservation?
    
    func rowHeight(at index: Int, allowUpdate: Bool, in tableView: UITableView) -> CGFloat {
        let rows = displayedRows(allowUpdate: allowUpdate)
        guard rows.indices.contains(index) else {
            return UITableView.automaticDimension
        }
        
        switch rows[index] {
        case .releaseNotes:
            return min(
                tableView.bounds.height * UX.releaseNotesHeightRatio,
                UX.maximumReleaseNotesHeight
            )
        case .updateNow:
            return UITableView.automaticDimension
        }
    }
    
    func cell(at index: Int, allowUpdate: Bool, tintColor: UIColor?) -> UITableViewCell {
        let rows = displayedRows(allowUpdate: allowUpdate)
        guard rows.indices.contains(index) else {
            return UITableViewCell()
        }
        
        switch rows[index] {
        case .releaseNotes:
            return UpdateReleaseNotesCell()
        case .updateNow:
            let cell = SettingsViewUtils.actionCell(title: NSLocalizedString("Update Now", comment: ""), tintColor: tintColor)
            cell.textLabel?.textAlignment = .center
            return cell
        }
    }
    
    func trollStoreFooterView() -> UIView {
        return footerView(text: NSLocalizedString("The update downloads in Reynard, then TrollStore installs it.", comment: ""))
    }
    
    func unsupportedUpdatesFooterView() -> UIView {
        return footerView(
            text: NSLocalizedString("This build does not support in-app updates. Visit the project's Releases page to download the latest version of the app.", comment: "")
        )
    }
    
    private func footerView(text: String) -> UIView {
        let footerView = UITableViewHeaderFooterView(reuseIdentifier: nil)
        footerView.contentView.preservesSuperviewLayoutMargins = true
        
        let footerLabel = UILabel()
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.numberOfLines = 0
        footerLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        footerLabel.adjustsFontForContentSizeCategory = true
        footerLabel.textColor = .secondaryLabel
        footerLabel.text = text
        
        footerView.contentView.addSubview(footerLabel)
        NSLayoutConstraint.activate([
            footerLabel.leadingAnchor.constraint(equalTo: footerView.contentView.layoutMarginsGuide.leadingAnchor),
            footerLabel.trailingAnchor.constraint(equalTo: footerView.contentView.layoutMarginsGuide.trailingAnchor),
            footerLabel.topAnchor.constraint(equalTo: footerView.contentView.layoutMarginsGuide.topAnchor),
            footerLabel.bottomAnchor.constraint(equalTo: footerView.contentView.layoutMarginsGuide.bottomAnchor),
        ])
        
        return footerView
    }
    
    func selectRow(at index: Int, allowUpdate: Bool, from viewController: UIViewController) {
        let rows = displayedRows(allowUpdate: allowUpdate)
        guard rows.indices.contains(index), rows[index] == .updateNow else {
            return
        }
        beginUpdate(from: viewController)
    }
    
    private func displayedRows(allowUpdate: Bool) -> [Row] {
        guard allowUpdate else {
            return [.releaseNotes]
        }
        return Row.allCases
    }
    
    private func beginUpdate(from viewController: UIViewController) {
        guard let updateFeedData = BrowserUpdates.shared.sourceData,
              let updateFeed = try? JSONSerialization.jsonObject(with: updateFeedData) as? [String: Any],
              let appEntries = updateFeed["apps"] as? [[String: Any]],
              let appEntry = appEntries.first,
              let versions = appEntry["versions"] as? [[String: Any]],
              let latestEntry = versions.first,
              let packageURLString = latestEntry["downloadURL"] as? String,
              let packageURL = URL(string: packageURLString) else {
            AlertPresenter.show(title: NSLocalizedString("Update Unavailable", comment: ""), message: NSLocalizedString("Could not retrieve the download URL.", comment: ""), in: viewController.view.window)
            return
        }
        
        let expectedSize = latestEntry["size"] as? Int
        if installedThroughTrollStore {
            let packageFileName = isJailbreakBuild ? "Reynard-Jailbroken.ipa" : "Reynard-TrollStore.tipa"
            let trollStorePackageURLString = packageURLString.replacingOccurrences(
                of: "Reynard.ipa",
                with: packageFileName
            )
            // TrollStore's own URL install (apple-magnifier://install?url=) failed on the phone with
            // NSPOSIXErrorDomain 2 inside TrollStore's download task. Reynard downloads the package
            // itself and hands the local file to TrollStore.
            downloadUpdate(
                from: URL(string: trollStorePackageURLString) ?? packageURL,
                fileName: packageFileName,
                expectedSize: expectedSize,
                message: NSLocalizedString("When the download finishes, TrollStore opens and installs the update.", comment: ""),
                opensInTrollStore: true,
                viewController: viewController
            )
        } else {
            downloadUpdate(
                from: packageURL,
                fileName: "Reynard.ipa",
                expectedSize: expectedSize,
                message: NSLocalizedString("When the download finishes, choose the app that you used to sideload Reynard in the share sheet to install the update.", comment: ""),
                viewController: viewController
            )
        }
    }
    
    private func downloadUpdate(
        from url: URL,
        fileName: String,
        expectedSize: Int?,
        message: String,
        opensInTrollStore: Bool = false,
        viewController: UIViewController
    ) {
        // Temporary directory: the package is not kept (BrowserUpdates also deletes it at launch).
        let destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        if isDownloadedUpdateCurrent(at: destinationURL, expectedSize: expectedSize) {
            installDownloadedUpdate(at: destinationURL, opensInTrollStore: opensInTrollStore, from: viewController)
            return
        }
        
        let alert = UIAlertController(title: NSLocalizedString("Downloading Update", comment: ""), message: message, preferredStyle: .alert)
        let progressView = UIProgressView(progressViewStyle: .default)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progress = 0
        
        let session = URLSession(configuration: .default)
        let task = session.downloadTask(with: url) { [weak self, weak viewController, weak alert] location, _, error in
            // The system deletes `location` when this handler returns: move it before going async.
            let moveError: Error? = location.flatMap { location in
                try? FileManager.default.removeItem(at: destinationURL)
                do {
                    try FileManager.default.moveItem(at: location, to: destinationURL)
                    return nil
                } catch {
                    return error
                }
            }
            DispatchQueue.main.async {
                guard let self,
                      let viewController,
                      let alert else {
                    return
                }
                
                self.updateProgressObservation = nil
                self.activeUpdateTask = nil
                
                if let error = error ?? moveError {
                    let nsError = error as NSError
                    guard nsError.domain != NSURLErrorDomain || nsError.code != NSURLErrorCancelled else {
                        return
                    }
                    
                    SettingsViewUtils.dismissPresentedAlert(alert, from: viewController) {
                        AlertPresenter.show(title: NSLocalizedString("Download Failed", comment: ""), message: error.localizedDescription, in: viewController.view.window)
                    }
                    return
                }
                
                guard location != nil else {
                    return
                }
                
                SettingsViewUtils.dismissPresentedAlert(alert, from: viewController) {
                    self.installDownloadedUpdate(at: destinationURL, opensInTrollStore: opensInTrollStore, from: viewController)
                }
            }
        }
        activeUpdateTask = task
        
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { [weak self] _ in
            self?.activeUpdateTask?.cancel()
            self?.activeUpdateTask = nil
            self?.updateProgressObservation = nil
        })
        
        viewController.present(alert, animated: true) { [weak self, weak task] in
            guard let self,
                  let task else {
                return
            }
            
            SettingsViewUtils.addProgressView(progressView, to: alert)
            self.updateProgressObservation = task.progress.observe(\.fractionCompleted, options: [.new]) { [weak progressView] progress, _ in
                DispatchQueue.main.async {
                    progressView?.setProgress(Float(progress.fractionCompleted), animated: true)
                }
            }
            task.resume()
        }
    }
    
    private func isDownloadedUpdateCurrent(at updateFileURL: URL, expectedSize: Int?) -> Bool {
        guard FileManager.default.fileExists(atPath: updateFileURL.path),
              let expectedSize,
              let attributes = try? FileManager.default.attributesOfItem(atPath: updateFileURL.path),
              let cachedSize = attributes[.size] as? NSNumber else {
            return false
        }
        
        return cachedSize.int64Value == Int64(expectedSize)
    }
    
    private func installDownloadedUpdate(at updateFileURL: URL, opensInTrollStore: Bool, from viewController: UIViewController) {
        if opensInTrollStore, openInTrollStore(updateFileURL) {
            return
        }
        shareDownloadedUpdate(at: updateFileURL, from: viewController)
    }
    
    /// Opens the package in TrollStore directly, like "Open in" from the share sheet,
    /// through the private LSApplicationWorkspace. False when TrollStore is missing.
    private func openInTrollStore(_ fileURL: URL) -> Bool {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject else {
            return false
        }
        let isInstalledSelector = NSSelectorFromString("applicationIsInstalled:")
        let openSelector = NSSelectorFromString("operationToOpenResource:usingApplication:userInfo:")
        guard workspace.responds(to: isInstalledSelector), workspace.responds(to: openSelector) else {
            return false
        }
        typealias IsInstalled = @convention(c) (NSObject, Selector, NSString) -> Bool
        typealias OpenResource = @convention(c) (NSObject, Selector, NSURL, NSString, NSDictionary?) -> Unmanaged<Operation>?
        let isInstalled = unsafeBitCast(workspace.method(for: isInstalledSelector), to: IsInstalled.self)
        let openResource = unsafeBitCast(workspace.method(for: openSelector), to: OpenResource.self)
        for bundleID in ["com.opa334.TrollStore", "com.opa334.TrollStoreLite"] where isInstalled(workspace, isInstalledSelector, bundleID as NSString) {
            guard let operation = openResource(workspace, openSelector, fileURL as NSURL, bundleID as NSString, nil)?.takeUnretainedValue() else {
                continue
            }
            operation.start()
            return true
        }
        return false
    }
    
    private func shareDownloadedUpdate(at updateFileURL: URL, from viewController: UIViewController) {
        let activityController = UIActivityViewController(activityItems: [updateFileURL], applicationActivities: nil)
        if let popover = activityController.popoverPresentationController {
            popover.sourceView = viewController.view
            popover.sourceRect = CGRect(
                x: viewController.view.bounds.midX,
                y: viewController.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }
        viewController.present(activityController, animated: true)
    }
}
