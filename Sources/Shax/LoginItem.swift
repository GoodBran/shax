import AppKit
import ServiceManagement
import ShaxKit

/// Opens Span at login, so a restart brings back what was on. macOS lists it under Login Items.
@MainActor
enum LoginItem {
    private static let added = "addedLoginItem"
    /// A copy outside Applications may be gone by the next login.
    static var available: Bool { Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications" }
    static var enabled: Bool { available && SMAppService.mainApp.status == .enabled }

    /// After the first connection only. Turning it off afterwards, here or in System Settings, is final.
    static func addOnce() {
        guard available, !UserDefaults.standard.bool(forKey: added) else { return }
        UserDefaults.standard.set(true, forKey: added)
        if SMAppService.mainApp.status == .notRegistered { try? SMAppService.mainApp.register() }
    }

    static func set(_ on: Bool) throws {
        UserDefaults.standard.set(true, forKey: added)
        let service = SMAppService.mainApp
        do { on ? try service.register() : try service.unregister() } catch {
            guard on, service.status == .requiresApproval else {
                throw Problem("macOS couldn’t change this. Check Login Items & Extensions in System Settings.")
            }
        }
        if on, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// Whether macOS opened Span at login, and not a person.
    static var opened: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)
    }
}
