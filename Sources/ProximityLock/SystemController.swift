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
        static let abortPollSlice: useconds_t = 25_000
    }

    private let unlockQueue = DispatchQueue(label: "com.proximitylock.unlock", qos: .userInitiated)
    private let unlockStateLock = NSLock()
    private var unlockGeneration: UInt64 = 0
    private var loginFrameworkHandle: UnsafeMutableRawPointer?
    private var lockScreenSymbol: LockScreenFunction?
    private var screenLockedObserver: NSObjectProtocol?
    private var screenUnlockedObserver: NSObjectProtocol?
    private var workspaceWakeObserver: NSObjectProtocol?
    private var screensWakeObserver: NSObjectProtocol?

    var onScreenLockStateChanged: ((Bool) -> Void)?
    var onSystemDidWake: (() -> Void)?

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
            queue: nil
        ) { [weak self] _ in
            self?.cancelPendingUnlock()
            DispatchQueue.main.async {
                self?.onScreenLockStateChanged?(false)
            }
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceWakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemDidWake?()
        }
        screensWakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemDidWake?()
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
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        if let observer = workspaceWakeObserver {
            workspaceCenter.removeObserver(observer)
        }
        if let observer = screensWakeObserver {
            workspaceCenter.removeObserver(observer)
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

    func activeDisplaySleepPreventorDescription() -> String? {
        var assertionsRef: Unmanaged<CFDictionary>?
        let status = IOPMCopyAssertionsByProcess(&assertionsRef)
        guard status == kIOReturnSuccess,
              let byProcess = assertionsRef?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return nil
        }

        let currentPID = getpid()
        let displayPreventorTypes: Set<String> = [
            "PreventUserIdleDisplaySleep",
            "NoDisplaySleepAssertion"
        ]
        let mediaOrMeetingKeywords = [
            "video", "audio", "media", "meeting", "conference", "zoom",
            "webrtc", "call", "movie", "play", "stream", "screen",
            "share", "present", "keynote", "powerpoint", "quicktime",
            "iina", "vlc", "netflix", "youtube", "bilibili", "tencent", "feishu", "lark"
        ]

        for (pid, assertions) in byProcess {
            if pid.int32Value == currentPID {
                continue
            }
            let processName = NSRunningApplication(processIdentifier: pid.int32Value)?.localizedName ?? "PID \(pid.int32Value)"
            let lowerProcess = processName.lowercased()
            for assertion in assertions {
                guard let assertionType = assertion[kIOPMAssertionTypeKey as String] as? String,
                      displayPreventorTypes.contains(assertionType) else {
                    continue
                }
                let assertionName = (assertion[kIOPMAssertionNameKey as String] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let lowerName = assertionName.lowercased()

                // Ignore generic always-on Electron/IDE placeholder assertions (e.g. "Electron") that are not media/meetings.
                if lowerName == "electron" || lowerName == "caffeinate" || lowerName.isEmpty {
                    continue
                }

                let matchesMediaOrMeeting = mediaOrMeetingKeywords.contains { keyword in
                    lowerName.contains(keyword) || lowerProcess.contains(keyword)
                }
                if matchesMediaOrMeeting {
                    return "\(processName) (\(assertionName))"
                }
            }
        }
        return nil
    }

    func hasDisplaySleepPreventor() -> Bool {
        activeDisplaySleepPreventorDescription() != nil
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

    func openBluetoothSettings(forPrivacy: Bool = false) {
        let primaryURLString = forPrivacy
            ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            : "x-apple.systempreferences:com.apple.BluetoothSettings"
        if let url = URL(string: primaryURLString), NSWorkspace.shared.open(url) {
            return
        }
        if let fallbackURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    func cancelPendingUnlock() {
        unlockStateLock.lock()
        unlockGeneration &+= 1
        unlockStateLock.unlock()
    }

    private func beginUnlockGeneration() -> UInt64 {
        unlockStateLock.lock()
        unlockGeneration &+= 1
        let generation = unlockGeneration
        unlockStateLock.unlock()
        return generation
    }

    private func currentUnlockGeneration() -> UInt64 {
        unlockStateLock.lock()
        let generation = unlockGeneration
        unlockStateLock.unlock()
        return generation
    }

    private func shouldAbortUnlock(generation: UInt64) -> Bool {
        if currentUnlockGeneration() != generation {
            return true
        }
        return !isScreenLocked()
    }

    private func sleepInterruptibly(microseconds total: useconds_t, generation: UInt64) -> Bool {
        var remaining = total
        while remaining > 0 {
            if shouldAbortUnlock(generation: generation) {
                return false
            }
            let slice = min(remaining, UnlockTypingDelayMicros.abortPollSlice)
            usleep(slice)
            remaining -= slice
        }
        return !shouldAbortUnlock(generation: generation)
    }

    func wakeAndTypePassword(_ password: String) {
        guard !password.isEmpty else { return }

        let generation = beginUnlockGeneration()

        unlockQueue.async { [weak self] in
            guard let self else { return }
            guard !self.shouldAbortUnlock(generation: generation) else { return }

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

            guard self.sleepInterruptibly(
                microseconds: UnlockTypingDelayMicros.postWake,
                generation: generation
            ) else {
                return
            }

            let source = CGEventSource(stateID: .hidSystemState)

            guard !self.shouldAbortUnlock(generation: generation) else { return }
            Self.postKey(source: source, virtualKey: HardwareKeyCode.letterA.rawValue, flags: .maskCommand)

            guard self.sleepInterruptibly(
                microseconds: UnlockTypingDelayMicros.betweenSelectAndDelete,
                generation: generation
            ) else {
                return
            }

            guard !self.shouldAbortUnlock(generation: generation) else { return }
            Self.postKey(source: source, virtualKey: HardwareKeyCode.deleteBackward.rawValue, flags: [])

            guard self.sleepInterruptibly(
                microseconds: UnlockTypingDelayMicros.postClearField,
                generation: generation
            ) else {
                return
            }

            for character in password {
                guard !self.shouldAbortUnlock(generation: generation) else { return }

                var utf16Units = Array(String(character).utf16)
                guard !utf16Units.isEmpty else { continue }

                if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                    keyDown.flags = []
                    keyDown.keyboardSetUnicodeString(
                        stringLength: utf16Units.count,
                        unicodeString: &utf16Units
                    )
                    keyDown.post(tap: .cghidEventTap)
                }
                if let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                    keyUp.flags = []
                    keyUp.keyboardSetUnicodeString(
                        stringLength: utf16Units.count,
                        unicodeString: &utf16Units
                    )
                    keyUp.post(tap: .cghidEventTap)
                }
                guard self.sleepInterruptibly(
                    microseconds: UnlockTypingDelayMicros.betweenCharacters,
                    generation: generation
                ) else {
                    return
                }
            }

            guard self.sleepInterruptibly(
                microseconds: UnlockTypingDelayMicros.beforeSubmit,
                generation: generation
            ) else {
                return
            }

            guard !self.shouldAbortUnlock(generation: generation) else { return }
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
