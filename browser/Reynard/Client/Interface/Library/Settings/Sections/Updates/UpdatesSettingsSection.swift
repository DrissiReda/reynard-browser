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
        // On the phone, TrollStore's URL install (apple-magnifier://install?url=) failed inside its own
        // download (NSPOSIXErrorDomain 2), and a package opened in TrollStore from the share sheet did
        // nothing. So Reynard downloads the package and runs TrollStore's installer itself, as
        // TrollStore's Install button does. Without the installer, the share sheet is left.
        let helper = isTrollStore ? trollStoreHelperPath() : nil
        let message = helper != nil
            ? NSLocalizedString("When the download finishes, TrollStore installs the update.", comment: "")
            : NSLocalizedString("When the download finishes, choose the app that you used to sideload Reynard in the share sheet to install the update.", comment: "")
        downloadUpdate(from: packageURL, fileName: packageFileName, expectedSize: expectedSize, message: message, viewController: viewController) { [weak self, weak viewController] fileURL in
            guard let self, let viewController else { return }
            if let helper {
                self.installWithTrollStore(fileURL, helper: helper, from: viewController)
            } else {
                self.shareDownloadedUpdate(at: fileURL, from: viewController)
            }
        }
    }
    
    private func installWithTrollStore(_ packageURL: URL, helper: String, from viewController: UIViewController) {
        // On an update TrollStore's installer closes Reynard before it replaces the app, so the result alerts
        // below show only when it did not get that far.
        let alert = UIAlertController(title: NSLocalizedString("Installing Update", comment: ""), message: NSLocalizedString("TrollStore is installing the update. Reynard closes when TrollStore replaces it. Then open Reynard again.", comment: ""), preferredStyle: .alert)
        // The installer reports no progress: a spinner and the time since it started show that it runs.
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let elapsedLabel = UILabel()
        elapsedLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.smallSystemFontSize, weight: .regular)
        elapsedLabel.textColor = .secondaryLabel
        let started = Date()
        let showElapsed = {
            let seconds = Int(Date().timeIntervalSince(started))
            elapsedLabel.text = String(format: NSLocalizedString("%d:%02d elapsed", comment: ""), seconds / 60, seconds % 60)
        }
        showElapsed()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in showElapsed() }
        let stack = UIStackView(arrangedSubviews: [spinner, elapsedLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = UIViewController()
        content.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.view.centerYAnchor),
        ])
        content.preferredContentSize = CGSize(width: 0, height: 64)
        // UIAlertController's private content view controller sits between the message and the buttons.
        alert.setValue(content, forKey: "contentViewController")
        // Keep the screen on while the install runs.
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        viewController.present(alert, animated: true) {
            DispatchQueue.global(qos: .userInitiated).async {
                let status = spawnRoot(helper, ["install", packageURL.path])
                DispatchQueue.main.async { [weak self, weak viewController] in
                    timer.invalidate()
                    UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
                    guard let viewController else { return }
                    SettingsViewUtils.dismissPresentedAlert(alert, from: viewController) {
                        // Like TrollStore: 182 (reboot required) and 184 (warning) still installed the app.
                        if [0, 182, 184].contains(status) {
                            let done = UIAlertController(title: NSLocalizedString("Update Installed", comment: ""), message: NSLocalizedString("Reopen Reynard to use the new version.", comment: ""), preferredStyle: .alert)
                            done.addAction(UIAlertAction(title: NSLocalizedString("Close Reynard", comment: ""), style: .default) { _ in exit(0) })
                            viewController.present(done, animated: true)
                            return
                        }
                        let failed = UIAlertController(title: NSLocalizedString("Install Failed", comment: ""), message: String(format: NSLocalizedString("TrollStore's installer returned error %d. You can open the package in TrollStore instead.", comment: ""), status), preferredStyle: .alert)
                        failed.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
                        failed.addAction(UIAlertAction(title: NSLocalizedString("Open In…", comment: ""), style: .default) { _ in
                            self?.shareDownloadedUpdate(at: packageURL, from: viewController)
                        })
                        viewController.present(failed, animated: true)
                    }
                }
            }
        }
    }
    
    private func downloadUpdate(
        from url: URL,
        fileName: String,
        expectedSize: Int?,
        message: String,
        viewController: UIViewController,
        completion: @escaping (URL) -> Void
    ) {
        // Use the temporary directory, because the package is not kept. BrowserUpdates also deletes it
        // at launch.
        let destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        if isDownloadedUpdateCurrent(at: destinationURL, expectedSize: expectedSize) {
            completion(destinationURL)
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
                    completion(destinationURL)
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
