import SwiftUI
import UIKit
import Combine
import SporaKit

/// Sharing on iPhone runs only while the app is on screen: iOS suspends an
/// app in the background, and its shares' sessions with it. This keeps the
/// screen from locking while a share runs, pauses the shares when the app
/// leaves the screen (after a short grace, so a glance at another app costs
/// nothing), says so in a notification, and starts them again when the app
/// comes back.
@MainActor
final class ForegroundSharing: ObservableObject {
    private static let tag = "ForegroundSharing"
    /// How long shares keep running after the app leaves the screen. iOS
    /// gives a background task about half a minute; this stays inside it.
    private static let grace: TimeInterval = 20
    /// A pause shorter than this is not worth a notice on return.
    private static let noticeFloor: TimeInterval = 5
    /// The shares a pause stopped and when, in the defaults too: iOS may
    /// end the suspended app (for memory), and the notice says that opening
    /// Spora starts them again. Taken at the next launch, cleared on return.
    private static let pausedKey = "spora.sharing.paused"

    /// The full-screen sharing screen is up.
    @Published var liveShown = false
    /// The sharing screen is dimmed (dark, the display turned down).
    @Published private(set) var dimmed = false
    /// Back from a pause that long: the home screen says so once.
    @Published var resumedAfter: TimeInterval?

    private let controller: AppController
    private var observers: Set<AnyCancellable> = []
    private var wasSharing = false
    private var askedNotifications = false
    private var paused: [String] = []
    private var pausedAt: Date?
    private var keepLiveClosedOnce = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var graceTimer: DispatchWorkItem?
    private var brightnessBeforeDim: CGFloat?
    /// The app's memory in the log while a share runs.
    private let memory = MemoryWatch(tag: ForegroundSharing.tag)

    init(controller: AppController) {
        self.controller = controller
        let model = controller.model
        model.$activeShares.map { _ in () }
            .merge(with: model.$startingShares.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.sharesChanged() }
            .store(in: &observers)
    }

    /// A share runs or is starting.
    var isSharing: Bool {
        !controller.model.activeShares.isEmpty || !controller.model.startingShares.isEmpty
    }

    private func sharesChanged() {
        let now = isSharing
        // The display stays on while a share runs: locking it would pause
        // the share
        UIApplication.shared.isIdleTimerDisabled = now
        if !controller.model.activeShares.isEmpty && !askedNotifications {
            // Once a share really runs (not a seeded state): the pause
            // notice needs the permission before the app leaves the screen
            askedNotifications = true
            if !controller.persistenceSuppressed { controller.askNotificationPermission() }
        }
        if now && !wasSharing {
            if keepLiveClosedOnce { keepLiveClosedOnce = false } else { liveShown = true }
            memory.start()
        } else if !now {
            setDimmed(false)
            liveShown = false
            if wasSharing { memory.stop() }
        }
        wasSharing = now
    }

    // MARK: - Dimming

    /// The sharing screen goes dark and the display down, for a long
    /// session; a tap brings both back.
    func setDimmed(_ on: Bool) {
        guard on != dimmed else { return }
        dimmed = on
        guard let screen = Self.screen else { return }
        if on {
            brightnessBeforeDim = screen.brightness
            screen.brightness = min(screen.brightness, 0.05)
        } else if let before = brightnessBeforeDim {
            screen.brightness = before
            brightnessBeforeDim = nil
        }
    }

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    // MARK: - Leaving and returning

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background: leftScreen()
        case .active: returned()
        default: break // inactive: Control Centre, a call's banner; nothing stops
        }
    }

    private func leftScreen() {
        // The display's brightness is the user's again, whatever happens next
        setDimmed(false)
        guard isSharing, backgroundTask == .invalid else { return }
        SporaLog.i(Self.tag, "left the screen while sharing: pausing in \(Int(Self.grace)) s")
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "spora.sharing.grace") { [weak self] in
            // iOS is about to suspend the app, grace or not
            Task { @MainActor in self?.pause() }
        }
        let timer = DispatchWorkItem { [weak self] in self?.pause() }
        graceTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.grace, execute: timer)
    }

    private func pause() {
        graceTimer?.cancel()
        graceTimer = nil
        if isSharing {
            let names = controller.runningShareNames
            let at = Date()
            paused = controller.pauseShares()
            pausedAt = at
            UserDefaults.standard.set(["at": at.timeIntervalSince1970, "ids": paused] as [String: Any],
                                      forKey: Self.pausedKey)
            SporaLog.i(Self.tag, "paused \(paused.count) shares")
            controller.notifySharingPaused(names: names)
        }
        endBackgroundTask()
    }

    /// At launch: the shares an earlier process paused, if iOS ended it
    /// before the app came back.
    func launched() {
        returned()
    }

    private func returned() {
        graceTimer?.cancel()
        graceTimer = nil
        endBackgroundTask()
        controller.clearSharingPaused()
        if paused.isEmpty, let kept = UserDefaults.standard.dictionary(forKey: Self.pausedKey),
           let at = kept["at"] as? Double, let ids = kept["ids"] as? [String] {
            paused = ids
            pausedAt = Date(timeIntervalSince1970: at)
            SporaLog.i(Self.tag, "a pause of an earlier process: \(paused.count) shares")
        }
        UserDefaults.standard.removeObject(forKey: Self.pausedKey)
        guard !paused.isEmpty else { return }
        let ids = paused
        let away = pausedAt.map { Date().timeIntervalSince($0) } ?? 0
        paused = []
        pausedAt = nil
        SporaLog.i(Self.tag, "back after \(Int(away)) s: resuming \(ids.count) shares")
        // Back on the home screen, which says what happened
        keepLiveClosedOnce = true
        controller.resumeShares(ids)
        if !isSharing { keepLiveClosedOnce = false } // none of them is saved any more
        if away >= Self.noticeFloor { resumedAfter = away }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    #if DEBUG
    /// The harness: the state after a pause of `seconds`, without one.
    func debugResumed(after seconds: TimeInterval) {
        liveShown = false
        resumedAfter = seconds
    }
    #endif
}
