// dmbar — Instagram DMs in the macOS menu bar.
// Copyright (C) 2026 Jacob Wiltshire
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. See LICENSE.

import AppKit
import Observation
import Sparkle
import os

/// Sparkle, reading the appcast on the latest GitHub release. Updates download
/// in the background and install as soon as nothing of dmbar is on screen,
/// since a menu bar app is rarely quit and Sparkle otherwise waits for that.
@Observable
final class Updater: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    @ObservationIgnored private let log = Logger(subsystem: "sh.rcn.dmbar", category: "update")
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    /// Sparkle's go-ahead for a downloaded update, held until dmbar is idle.
    @ObservationIgnored private var installNow: (() -> Void)?
    /// Whether anything of dmbar is showing, so an install would interrupt.
    @ObservationIgnored var busy: () -> Bool = { false }

    private(set) var installsAutomatically = false
    var running: Bool { controller != nil }

    /// DMBAR_APPCAST points Sparkle at another feed, for trying an update
    /// end to end; it also turns the updater on in the demo.
    private nonisolated static let appcastOverride = ProcessInfo.processInfo.environment["DMBAR_APPCAST"]

    /// Starts checking. Only a real bundle can update itself, so `swift run`
    /// and the demo leave it off.
    func start() {
        let env = ProcessInfo.processInfo.environment
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              env["DMBAR_DEMO"] == nil || Self.appcastOverride != nil
        else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        installsAutomatically = controller.updater.automaticallyDownloadsUpdates
        // Sparkle skips the first launch's check; a test feed shouldn't wait.
        if Self.appcastOverride != nil { controller.updater.checkForUpdatesInBackground() }
    }

    func setInstallsAutomatically(_ on: Bool) {
        guard let controller else { return }
        controller.updater.automaticallyDownloadsUpdates = on
        installsAutomatically = controller.updater.automaticallyDownloadsUpdates
    }

    func checkNow() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    /// Call when something of dmbar's closes: installs a waiting update if
    /// nothing else is still open.
    func idle() {
        // Turned off after the download: it waits for the next quit instead.
        guard let installNow, installsAutomatically, !busy() else { return }
        self.installNow = nil
        log.notice("installing the downloaded update")
        installNow()
    }

    // MARK: SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? { Self.appcastOverride }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        log.notice("update \(item.displayVersionString, privacy: .public) downloaded")
        installNow = immediateInstallationBlock
        idle()
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        log.error("update stopped: \(error.localizedDescription, privacy: .public)")
    }

    // MARK: SPUStandardUserDriverDelegate

    /// dmbar has no Dock icon, so Sparkle's windows would open behind others.
    /// Saying gentle reminders are supported stops Sparkle warning about it.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        NSApp.activate()
    }
}
