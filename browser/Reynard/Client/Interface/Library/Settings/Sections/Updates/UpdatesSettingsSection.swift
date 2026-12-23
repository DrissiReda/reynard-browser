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
        case otherVersion
    }
    
    func rowCount(allowUpdate: Bool) -> Int {
        return displayedRows(allowUpdate: allowUpdate).count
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
        case .updateNow, .otherVersion:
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
        case .otherVersion:
            let cell = SettingsViewUtils.actionCell(title: NSLocalizedString("Install Another Version", comment: ""), tintColor: tintColor)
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
        guard rows.indices.contains(index) else {
            return
        }
        switch rows[index] {
        case .updateNow:
            beginUpdate(with: BrowserUpdates.shared.updateEntry, from: viewController)
        case .otherVersion:
            chooseOtherVersion(from: viewController, sourceView: (viewController as? UITableViewController)?.tableView)
        case .releaseNotes:
            break
        }
    }
    
    private func displayedRows(allowUpdate: Bool) -> [Row] {
        var rows: [Row] = []
        if BrowserUpdates.shared.hasUpdate {
            rows += allowUpdate ? [.releaseNotes, .updateNow] : [.releaseNotes]
        }
        if allowUpdate, !otherVersions.isEmpty {
            rows.append(.otherVersion)
        }
        return rows
    }
    
    /// Feed versions other than the installed one, newest first, for rolling back after a bad update.
    private var otherVersions: [[String: Any]] {
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return BrowserUpdates.shared.feedVersions.filter {
            ($0["version"] as? String) != current && $0["downloadURL"] is String && BrowserUpdates.isSupportedOnDevice($0)
        }
    }
    
    private func chooseOtherVersion(from viewController: UIViewController, sourceView: UIView?) {
        let sheet = UIAlertController(
            title: NSLocalizedString("Install Another Version", comment: ""),
            message: NSLocalizedString("Installs the chosen build over this one. Your data is kept.", comment: ""),
            preferredStyle: .actionSheet
        )
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let dateFormatter = ISO8601DateFormatter()
        for entry in otherVersions {
            guard let version = entry["version"] as? String else { continue }
            var title = version
            if let date = (entry["date"] as? String).flatMap(dateFormatter.date(from:)) {
                title += " (" + DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none) + ")"
            }
            if !BrowserUpdates.isVersion(version, greaterThan: current) {
                title = String(format: NSLocalizedString("Roll back to %@", comment: ""), title)
            }
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self, weak viewController] _ in
                guard let self, let viewController else { return }
                self.beginUpdate(with: entry, from: viewController)
            })
        }
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = sourceView ?? viewController.view
            popover.sourceRect = CGRect(x: viewController.view.bounds.midX, y: viewController.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        viewController.present(sheet, animated: true)
    }
    
    private func beginUpdate(with latestEntry: [String: Any]?, from viewController: UIViewController) {
        guard let latestEntry,
              let packageURLString = latestEntry["downloadURL"] as? String,
              let packageURL = URL(string: packageURLString) else {
            AlertPresenter.show(title: NSLocalizedString("Update Unavailable", comment: ""), message: NSLocalizedString("Could not retrieve the download URL.", comment: ""), in: viewController.view.window)
            return
        }
        
        let expectedSize = latestEntry["size"] as? Int
        // One cached package per build, so a rollback never reuses another version's download.
        let version = (latestEntry["version"] as? String).map { $0 + "-" } ?? ""
        let isTrollStore = BrowserUpdates.shared.installedThroughTrollStore
        let packageFileName = version + (BrowserUpdates.shared.isJailbreakBuild ? "Reynard-Jailbroken.ipa" : isTrollStore ? "Reynard-TrollStore.tipa" : "Reynard.ipa")
        let download = { [weak self, weak viewController] in
            guard let self, let viewController else { return }
            self.downloadUpdate(
                from: packageURL,
                fileName: packageFileName,
                expectedSize: expectedSize,
                message: NSLocalizedString("When the download finishes, choose the app that you used to sideload Reynard in the share sheet to install the update.", comment: ""),
                viewController: viewController
            )
        }
        // TrollStore downloads and installs the package itself. Without its URL scheme
        // (turned off in TrollStore's settings), download here and offer the share sheet.
        guard isTrollStore, let installURL = Self.trollStoreInstallURL(for: packageURLString) else {
            download()
            return
        }
        UIApplication.shared.open(installURL) { opened in
            if !opened { download() }
        }
    }
    
    /// TrollStore reads the package URL as one query value. Every reserved character in it must be
    /// percent-encoded: the feed URLs carry "?" and "&", and an unencoded "&" cuts the URL short, so
    /// TrollStore downloaded the whole share folder instead of the package.
    static func trollStoreInstallURL(for packageURLString: String) -> URL? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = packageURLString.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            return nil
        }
        return URL(string: "apple-magnifier://install?url=" + encoded)
    }
    
    private func downloadUpdate(
        from url: URL,
        fileName: String,
        expectedSize: Int?,
        message: String,
        viewController: UIViewController
    ) {
        // Use the temporary directory, because the package is not kept. BrowserUpdates also deletes it
        // at launch.
        let destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        if isDownloadedUpdateCurrent(at: destinationURL, expectedSize: expectedSize) {
            shareDownloadedUpdate(at: destinationURL, from: viewController)
            return
        }
        
        let alert = UIAlertController(title: NSLocalizedString("Downloading Update", comment: ""), message: message, preferredStyle: .alert)
        let progressView = UIProgressView(progressViewStyle: .default)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progress = 0
        
        let session = URLSession(configuration: .default)
        let task = session.downloadTask(with: url) { [weak self, weak viewController, weak alert] location, response, error in
            // The system deletes `location` when this handler returns, so move it before going async.
            // An error page (expired share, missing file) must not reach the installer.
            let moveError: Error? = location.flatMap { location in
                if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                    return NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse, userInfo: [
                        NSLocalizedDescriptionKey: "HTTP \(status): " + HTTPURLResponse.localizedString(forStatusCode: status),
                    ])
                }
                try? FileManager.default.removeItem(at: destinationURL)
                do {
                    try FileManager.default.moveItem(at: location, to: destinationURL)
                } catch {
                    return error
                }
                let size = (try? FileManager.default.attributesOfItem(atPath: destinationURL.path))?[.size] as? NSNumber
                if let expectedSize, size?.int64Value != Int64(expectedSize) {
                    try? FileManager.default.removeItem(at: destinationURL)
                    return NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotDecodeContentData, userInfo: [
                        NSLocalizedDescriptionKey: NSLocalizedString("The downloaded update has the wrong size.", comment: ""),
                    ])
                }
                return nil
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
                    self.shareDownloadedUpdate(at: destinationURL, from: viewController)
                }
            }
        }
        activeUpdateTask = task
        
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { [weak self] _ in
            self?.activeUpdateTask?.cancel()
            self?.activeUpdateTask = nil
            self?.updateProgressObservation = nil
        })
        
        viewController.present(alert, animated: true) { [weak self, weak task, progressView] in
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
