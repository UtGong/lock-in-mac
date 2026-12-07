import AppKit
import Carbon
import CoreGraphics

enum FocusKeys {
    static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    static let emergency: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]

    static func isSystemEscape(_ key: Int, _ flags: CGEventFlags) -> Bool {
        (key == kVK_Escape && flags == [.maskCommand, .maskAlternate]) ||
        (key == kVK_ANSI_Q && flags == [.maskCommand, .maskControl])
    }

    static func blocks(_ key: Int, _ flags: CGEventFlags) -> Bool {
        switch key {
        case kVK_Tab, kVK_Space:
            return flags.contains(.maskCommand)
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            return flags == [.maskControl]
        case kVK_F3, kVK_F4:
            return flags.isEmpty
        case kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_Q:
            return flags == [.maskCommand] || flags == [.maskCommand, .maskAlternate]
        default:
            return false
        }
    }
}

@MainActor
final class InputGuard {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var lastInterruption: TimeInterval?
    private var exitHeldSince: TimeInterval?
    private var blockedKeys = Set<Int>()
    private var blockedButtons = Set<Int64>()

    var isEnforcing: () -> Bool = { false }
    var targetIsFrontmost: () -> Bool = { false }
    var allowsPointerAt: (CGPoint) -> Bool = { _ in false }
    var onEmergencyExit: () -> Void = {}
    var onFailure: () -> Void = {}

    func install() -> Bool {
        let eventTypes: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .scrollWheel,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseUp, .rightMouseUp, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]
        let mask = eventTypes.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return MainActor.assumeIsolated {
                    let guardTap = Unmanaged<InputGuard>.fromOpaque(context).takeUnretainedValue()
                    return guardTap.filter(type, event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }

        self.port = port
        self.source = source
        lastInterruption = nil
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        if !CGEvent.tapIsEnabled(tap: port) {
            remove()
            return false
        }
        return true
    }

    func remove() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        source = nil
        port = nil
        lastInterruption = nil
        resetInputState()
    }

    func resetInputState() {
        exitHeldSince = nil
        blockedKeys.removeAll()
        blockedButtons.removeAll()
    }

    func check(at now: TimeInterval) {
        guard let port else { return }
        if !CGEvent.tapIsEnabled(tap: port) {
            recoverTap(at: now)
        }
        if let exitHeldSince, now - exitHeldSince >= 3 {
            self.exitHeldSince = nil
            if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Escape)) {
                onEmergencyExit()
            }
        }
    }

    private func recoverTap(at now: TimeInterval) {
        guard let port else { return }
        resetInputState()
        if let lastInterruption, now - lastInterruption < 5 {
            onFailure()
            return
        }
        lastInterruption = now
        CGEvent.tapEnable(tap: port, enable: true)
        if !CGEvent.tapIsEnabled(tap: port) { onFailure() }
    }

    private func filter(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            DispatchQueue.main.async { [weak self] in
                self?.recoverTap(at: ProcessInfo.processInfo.systemUptime)
            }
            return nil
        }
        let pass = Unmanaged.passUnretained(event)
        guard isEnforcing() else { return pass }
        let frontmost = targetIsFrontmost()

        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            return allowsKey(type, event, frontmost: frontmost) ? pass : nil
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if frontmost && allowsPointerAt(event.location) {
                blockedButtons.remove(button)
                return pass
            }
            blockedButtons.insert(button)
            return nil
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            return blockedButtons.remove(button) == nil ? pass : nil
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            return frontmost && !blockedButtons.contains(button) ? pass : nil
        case .scrollWheel:
            return frontmost && allowsPointerAt(event.location) ? pass : nil
        default:
            return pass
        }
    }

    private func allowsKey(_ type: CGEventType, _ event: CGEvent, frontmost: Bool) -> Bool {
        let flags = event.flags.intersection(FocusKeys.modifiers)
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .flagsChanged {
            if flags != FocusKeys.emergency { exitHeldSince = nil }
            return true
        }
        if type == .keyUp {
            if key == kVK_Escape { exitHeldSince = nil }
            return blockedKeys.remove(key) == nil
        }
        if key == kVK_Escape, flags == FocusKeys.emergency {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                exitHeldSince = ProcessInfo.processInfo.systemUptime
            }
            blockedKeys.insert(key)
            return false
        }
        if FocusKeys.isSystemEscape(key, flags) {
            blockedKeys.remove(key)
            return true
        }
        if !frontmost || FocusKeys.blocks(key, flags) {
            blockedKeys.insert(key)
            return false
        }
        return !blockedKeys.contains(key)
    }
}
