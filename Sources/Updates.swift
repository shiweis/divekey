import AppKit
import Sparkle

/// Sparkle updates from the project's GitHub Releases appcast. The updater
/// starts only in builds that carry the release's public EdDSA key. Sparkle
/// asks before its first automatic check and only contacts the feed URL.
final class Updates: NSObject, SPUStandardUserDriverDelegate, NSMenuItemValidation {
    private var controller: SPUStandardUpdaterController?
    /// Whether a voice or Practice session is running. Scheduled alerts wait for it.
    var busy: () -> Bool = { false }
    /// A scheduled check found an update while DiveKey wasn't in front.
    /// The version string, or nil when the update session ends.
    var onReminder: (String?) -> Void = { _ in }
    /// Sparkle is about to show its update window. A menu bar app has to come
    /// forward first or the window opens behind other apps.
    var onPresent: () -> Void = {}

    static var configured: Bool { UpdateFeed.configured(Bundle.main.infoDictionary ?? [:]) }

    func start() {
        guard Self.configured, controller == nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                  userDriverDelegate: self)
    }

    // A user-initiated check may show an alert at any time. Installing quits
    // DiveKey through its normal quit path, which stops voice first.
    @objc func checkForUpdates(_ sender: Any?) {
        onPresent()
        controller?.checkForUpdates(sender)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(checkForUpdates(_:)) || controller?.updater.canCheckForUpdates == true
    }

    // A menu bar app gets gentle reminders. Sparkle shows a scheduled update
    // itself only near launch with nothing in progress. Otherwise DiveKey shows
    // a button in its window title bar and the user opens the update from there.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus && !busy()
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if handleShowingUpdate { onPresent() } else { onReminder(update.displayVersionString) }
    }

    func standardUserDriverWillFinishUpdateSession() { onReminder(nil) }
}
