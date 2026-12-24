import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import IOKit.pwr_mgt

final class SystemController {
    private typealias LockScreenFunction = @convention(c) () -> Void

    private enum HardwareKeyCode: CGKeyCode {
        case letterA = 0x00
        case returnKey = 0x24
        case deleteBackward = 0x33
    }

    private enum UnlockTypingDelayMicros {
        static let postWake: useconds_t = 450_000
        static let betweenSelectAndDelete: useconds_t = 30_000
        static let postClearField: useconds_t = 120_000
        static let betweenCharacters: useconds_t = 25_000
        static let beforeSubmit: useconds_t = 80_000
    }

    private let unlockQueue = DispatchQueue(label: "com.proximitylock.unlock", qos: .userInitiated)
    private var loginFrameworkHandle: UnsafeMutableRawPointer?
    private var lockScreenSymbol: LockScreenFunction?
    private var screenLockedObserver: NSObjectProtocol?
    private var screenUnlockedObserver: NSObjectProtocol?

    var onScreenLockStateChanged: ((Bool) -> Void)?

    init() {
        let center = DistributedNotificationCenter.default()
        screenLockedObserver = center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onScreenLockStateChanged?(true)
        }
        screenUnlockedObserver = center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onScreenLockStateChanged?(false)
        }
    }

    deinit {
        let center = DistributedNotificationCenter.default()
        if let observer = screenLockedObserver {
            center.removeObserver(observer)
        }
        if let observer = screenUnlockedObserver {
            center.removeObserver(observer)
        }
        if let handle = loginFrameworkHandle {
            dlclose(handle)
        }
    }

    @discardableResult
    func lockScreen() -> Bool {
        if lockScreenSymbol == nil {
            let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
            guard let handle = dlopen(path, RTLD_LAZY) else {
                return false
            }
            guard let symbol = dlsym(handle, "SACLockScreenImmediate") else {
                dlclose(handle)
                return false
            }
            loginFrameworkHandle = handle
            lockScreenSymbol = unsafeBitCast(symbol, to: LockScreenFunction.self)
        }

        lockScreenSymbol?()
        return true
    }

    func isScreenLocked() -> Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        if let locked = dictionary["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        if let lockedNumber = dictionary["CGSSessionScreenIsLocked"] as? NSNumber {
            return lockedNumber.boolValue
        }
        return false
    }

    func userIdleSeconds() -> TimeInterval {
        let eventTypes: [CGEventType] = [.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel]
        let intervals = eventTypes.compactMap { type -> TimeInterval? in
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            guard seconds.isFinite && seconds >= 0 else { return nil }
            return seconds
        }
        return intervals.min() ?? 0.0
    }

    func hasDisplaySleepPreventor() -> Bool {
        var assertionsRef: Unmanaged<CFDictionary>?
        let status = IOPMCopyAssertionsByProcess(&assertionsRef)
        guard status == kIOReturnSuccess,
              let byProcess = assertionsRef?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }

        let currentPID = getpid()
        let displayPreventorTypes: Set<String> = [
            "PreventUserIdleDisplaySleep",
            "NoDisplaySleepAssertion"
        ]

        for (pid, assertions) in byProcess {
            if pid.int32Value == currentPID {
                continue
            }
            for assertion in assertions {
                if let assertionType = assertion[kIOPMAssertionTypeKey as String] as? String,
                   displayPreventorTypes.contains(assertionType) {
                    return true
                }
            }
        }
        return false
    }

    func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(url)
        }
    }

    func wakeAndTypePassword(_ password: String) {
        guard !password.isEmpty else { return }

        unlockQueue.async {
            var assertionID: IOPMAssertionID = 0
            let wakeStatus = IOPMAssertionDeclareUserActivity(
                "ProximityLock wake" as CFString,
                kIOPMUserActiveLocal,
                &assertionID
            )
            defer {
                if wakeStatus == kIOReturnSuccess && assertionID != 0 {
                    IOPMAssertionRelease(assertionID)
                }
            }

            usleep(UnlockTypingDelayMicros.postWake)

            let source = CGEventSource(stateID: .hidSystemState)
            Self.postKey(source: source, virtualKey: HardwareKeyCode.letterA.rawValue, flags: .maskCommand)
            usleep(UnlockTypingDelayMicros.betweenSelectAndDelete)
            Self.postKey(source: source, virtualKey: HardwareKeyCode.deleteBackward.rawValue, flags: [])
            usleep(UnlockTypingDelayMicros.postClearField)

            for character in password {
                var utf16Units = Array(String(character).utf16)
                guard !utf16Units.isEmpty else { continue }

                if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                    keyDown.keyboardSetUnicodeString(
                        stringLength: utf16Units.count,
                        unicodeString: &utf16Units
                    )
                    keyDown.post(tap: .cghidEventTap)
                }
                if let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                    keyUp.keyboardSetUnicodeString(
                        stringLength: utf16Units.count,
                        unicodeString: &utf16Units
                    )
                    keyUp.post(tap: .cghidEventTap)
                }
                usleep(UnlockTypingDelayMicros.betweenCharacters)
            }

            usleep(UnlockTypingDelayMicros.beforeSubmit)
            Self.postKey(source: source, virtualKey: HardwareKeyCode.returnKey.rawValue, flags: [])
        }
    }

    private static func postKey(
        source: CGEventSource?,
        virtualKey: CGKeyCode,
        flags: CGEventFlags
    ) {
        if let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }
}
