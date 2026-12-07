import AppKit
import SwiftUI

@MainActor
final class SessionDisplay {
    private struct Status: Equatable {
        let app: String
        let time: String
        let description: String
    }

    private var timerPanel: NSPanel?
    private var shields: [NSPanel] = []
    private var lastTimerStatus: Status?
    private var lastShieldStatus: Status?

    static func menuBarContains(_ point: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let screenPoint = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        return NSScreen.screens.contains { screen in
            let topInset = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            let menuBand = CGRect(x: screen.frame.minX, y: screen.frame.maxY - topInset,
                                  width: screen.frame.width, height: topInset)
            return menuBand.contains(screenPoint)
        }
    }

    func showTimer(app: String, seconds: Int, running: Bool, on workFrame: CGRect?) {
        removeShields()
        guard let primary = NSScreen.screens.first else { return }
        let workScreen = workFrame.flatMap { frame in
            let point = CGPoint(x: frame.midX, y: primary.frame.maxY - frame.midY)
            return NSScreen.screens.first { $0.frame.contains(point) }
        }
        let screen = workScreen ?? NSScreen.main ?? primary
        let status = Status(app: app, time: FocusDuration.display(seconds: seconds),
                            description: running ? "Focus time remaining" : "Open an app window to continue")
        let size = NSSize(width: 244, height: 63)
        let frame = NSRect(x: screen.visibleFrame.maxX - size.width - 18, y: screen.visibleFrame.minY + 16,
                           width: size.width, height: size.height)
        let panel = timerPanel ?? makePanel(frame: frame, level: .floating)
        timerPanel = panel
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if status != lastTimerStatus {
            let view = HStack(spacing: 11) {
                Image(systemName: running ? "lock.fill" : "pause.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LockInTheme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.time)
                        .font(.system(size: 21, weight: .semibold, design: .monospaced))
                    Text(status.description)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LockInTheme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .frame(width: size.width, height: size.height)
            .foregroundStyle(LockInTheme.text)
            .background(LockInTheme.card, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(LockInTheme.border))
            .accessibilityElement(children: .combine)
            panel.contentView = NSHostingView(rootView: view)
            lastTimerStatus = status
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func showShield(app: String, seconds: Int) {
        timerPanel?.orderOut(nil)
        let status = Status(app: app, time: FocusDuration.display(seconds: seconds),
                            description: "Returning to \(app)")
        let frames = NSScreen.screens.map(\.frame)
        if shields.map(\.frame) != frames {
            removeShields()
            shields = frames.map { makePanel(frame: $0, level: .modalPanel) }
        }
        guard status != lastShieldStatus else { return }
        for panel in shields {
            let view = VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(LockInTheme.accent)
                    .accessibilityHidden(true)
                Text(status.description).font(.system(size: 27, weight: .semibold))
                Text(status.time).font(.system(size: 38, weight: .medium, design: .monospaced))
                Text("Hold Control–Option–Shift–Esc for 3 seconds to end early.")
                    .font(.system(size: 13)).foregroundStyle(LockInTheme.secondary)
            }
            .foregroundStyle(LockInTheme.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LockInTheme.background)
            panel.contentView = NSHostingView(rootView: view)
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        lastShieldStatus = status
    }

    func hide() {
        timerPanel?.orderOut(nil)
        removeShields()
    }

    private func removeShields() {
        guard !shields.isEmpty else { return }
        for panel in shields { panel.orderOut(nil) }
        shields.removeAll()
        lastShieldStatus = nil
    }

    private func makePanel(frame: CGRect, level: NSWindow.Level) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = level
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = level == .floating
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}
