import AppKit
import Carbon
import CoreGraphics

enum FocusKeys {
    static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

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
        case kVK_ANSI_Q:
            return flags.contains(.maskCommand) && !isSystemEscape(key, flags)
        case kVK_Escape:
            return flags.contains([.maskCommand, .maskAlternate, .maskShift])
        case kVK_ANSI_H, kVK_ANSI_M:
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
    private var blockedKeys = Set<Int>()
    private var blockedButtons = Set<Int64>()

    var isEnforcing: () -> Bool = { false }
    var allowedAppIsFrontmost: () -> Bool = { false }
    var allowsPointerAt: (CGPoint) -> Bool = { _ in false }
    var onFailure: () -> Void = {}

    func install() -> Bool {
        let eventTypes: [CGEventType] = [
            .keyDown, .keyUp, .scrollWheel,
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
        blockedKeys.removeAll()
        blockedButtons.removeAll()
    }

    func check(at now: TimeInterval) {
        guard let port else { return }
        if !CGEvent.tapIsEnabled(tap: port) {
            recoverTap(at: now)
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
        switch type {
        case .keyDown, .keyUp:
            return allowsKey(type, event) ? pass : nil
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if allowsPointerAt(event.location) {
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
            return blockedButtons.contains(button) ? nil : pass
        case .scrollWheel:
            return allowsPointerAt(event.location) ? pass : nil
        default:
            return pass
        }
    }

    private func allowsKey(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let flags = event.flags.intersection(FocusKeys.modifiers)
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            return blockedKeys.remove(key) == nil
        }
        if FocusKeys.isSystemEscape(key, flags) {
            blockedKeys.remove(key)
            return true
        }
        if !allowedAppIsFrontmost() || FocusKeys.blocks(key, flags) {
            blockedKeys.insert(key)
            return false
        }
        return !blockedKeys.contains(key)
    }
}
