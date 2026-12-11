import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import IOKit.hid
import ServiceManagement
import SwiftUI

/// The macOS permissions the app's features rely on.
public enum PermissionKind: String, CaseIterable, Sendable, Hashable {
    case fullDiskAccess
    case microphone
    case accessibility
    case screenRecording
    case inputMonitoring
    case loginItem

    public var title: String {
        switch self {
        case .fullDiskAccess: "Full Disk Access"
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        case .inputMonitoring: "Input Monitoring"
        case .loginItem: "Login Item"
        }
    }

    /// The button that asks for it, or opens where it is switched on.
    var requestTitle: String {
        switch self {
        case .microphone, .accessibility, .screenRecording, .inputMonitoring: "Allow…"
        case .fullDiskAccess, .loginItem: "Open System Settings…"
        }
    }

    /// Asks macOS, which also adds the app to the list in System Settings, and
    /// opens that list. Called only when the user asks.
    @MainActor
    func request() {
        switch self {
        case .microphone where AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined:
            Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            return
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        case .microphone, .fullDiskAccess, .loginItem:
            break
        }
        NSWorkspace.shared.open(settingsURL)
    }

    public var reason: String {
        switch self {
        case .fullDiskAccess: "Lets Optimiser watch folders such as Downloads and Desktop, and Cleaner see caches, app leftovers and the Trash."
        case .microphone: "Lets Dictation hear you."
        case .accessibility: "Lets Dictation and Spelling & Grammar read and type text in other apps, and Presentation Mode take clicks."
        case .screenRecording: "Lets Screenshots, Lid Fold and Words on Screen see the screen."
        case .inputMonitoring: "Lets Hyper Key notice the key you chose."
        case .loginItem: "Lets Ultra Mac open when you log in."
        }
    }

    public var settingsURL: URL {
        switch self {
        case .fullDiskAccess:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        case .microphone:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .inputMonitoring:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        case .loginItem:
            URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
        }
    }
}

/// Small seam so the panel can be previewed and tested without live systems.
public protocol PermissionChecking: Sendable {
    func isGranted(_ kind: PermissionKind) -> Bool
}

public struct SystemPermissionChecker: PermissionChecking {
    public init() {}

    public func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .fullDiskAccess:
            // Best-effort heuristic: a sandboxed/protected app cannot list
            // ~/Library/Safari without Full Disk Access. This is a guess, not
            // an authoritative TCC check — the folder may simply not exist —
            // but macOS exposes no direct "is FDA granted" API.
            let safari = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Safari")
            return (try? FileManager.default.contentsOfDirectory(atPath: safari.path)) != nil

        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

        case .accessibility:
            return AXIsProcessTrusted()

        case .screenRecording:
            return CGPreflightScreenCaptureAccess()

        case .inputMonitoring:
            return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted

        case .loginItem:
            return SMAppService.mainApp.status == .enabled
        }
    }
}
