import AppKit
import SwiftUI

@MainActor
private final class HUDState: ObservableObject {
    enum Mode { case timer, apps, confirmEnd }

    struct Snapshot: Equatable {
        var apps: [AppChoice] = []
        var frontID: String?
        var seconds = 0
        var status = ""
        var counting = false
    }

    @Published var snapshot = Snapshot()
    @Published var mode = Mode.timer

    var height: CGFloat {
        switch mode {
        case .timer: return 72
        case .apps: return 86 + CGFloat(min(snapshot.apps.count, 4)) * 36
        case .confirmEnd: return 143
        }
    }

    func toggle(_ target: Mode) {
        mode = mode == target ? .timer : target
    }
}

private struct HUDView: View {
    @ObservedObject var state: HUDState
    let width: CGFloat
    let switchApp: (AppChoice) -> Void
    let end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: state.snapshot.counting ? "lock.fill" : "pause.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LockInTheme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(FocusDuration.display(seconds: state.snapshot.seconds))
                        .font(.system(size: 21, weight: .semibold, design: .monospaced))
                        .accessibilityLabel("Time remaining")
                        .accessibilityValue(FocusDuration.display(seconds: state.snapshot.seconds))
                    Text(state.snapshot.status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LockInTheme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if state.snapshot.apps.count > 1 || state.snapshot.frontID == nil {
                    Button("Apps") { state.toggle(.apps) }
                        .accessibilityLabel("Switch focus app")
                }
                Button("End…") { state.toggle(.confirmEnd) }
                    .accessibilityLabel("End focus session early")
            }
            switch state.mode {
            case .timer:
                EmptyView()
            case .apps:
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(state.snapshot.apps) { app in
                            Button {
                                state.mode = .timer
                                switchApp(app)
                            } label: {
                                HStack {
                                    Text(app.name).lineLimit(1)
                                    Spacer()
                                    if app.id == state.snapshot.frontID {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(LockInTheme.accent)
                                            .accessibilityLabel("In front")
                                    }
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 30)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.trailing, 2)
                }
            case .confirmEnd:
                Divider()
                Text("End this focus session?")
                    .font(.system(size: 13, weight: .semibold))
                HStack {
                    Button("Keep Focusing") { state.mode = .timer }
                    Button("End Session", action: end)
                        .buttonStyle(.borderedProminent)
                        .tint(LockInTheme.accent)
                        .foregroundStyle(LockInTheme.background)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: width, height: state.height, alignment: .topLeading)
        .foregroundStyle(LockInTheme.text)
        .background(LockInTheme.card, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(LockInTheme.border).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }
}

private final class HUDHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class DesktopMaskView: NSView {
    var regions: [FocusDesktop.MaskRegion] = [] {
        didSet { if regions != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor(LockInTheme.background).cgColor)
        context.setBlendMode(.copy)
        context.fill(dirtyRect)
        for region in regions where region.frame.intersects(dirtyRect) {
            context.setBlendMode(region.revealsApp ? .clear : .copy)
            context.fill(region.frame)
        }
    }
}

@MainActor
final class SessionDisplay {
    static let maskLevel = NSWindow.Level.modalPanel

    private let hudWidth: CGFloat = 354
    private let state = HUDState()
    private var hud: NSPanel?
    private var masks: [NSPanel] = []

    var onSwitch: (AppChoice) -> Void = { _ in }
    var onEnd: () -> Void = {}

    static func menuBarContains(_ point: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let localPoint = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        return NSScreen.screens.contains { screen in
            let inset = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            return CGRect(x: screen.frame.minX, y: screen.frame.maxY - inset,
                          width: screen.frame.width, height: inset).contains(localPoint)
        }
    }

    func controlsContain(_ point: CGPoint) -> Bool {
        guard let hud, hud.isVisible, let primary = NSScreen.screens.first else { return false }
        return hud.frame.insetBy(dx: 6, dy: 6).contains(CGPoint(x: point.x, y: primary.frame.maxY - point.y))
    }

    func show(apps: [AppChoice], frontID: String?, seconds: Int, status: String, counting: Bool,
              workWindow: CGRect?, regions: [FocusDesktop.MaskRegion]) {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let frames = screens.map(\.frame)
        if masks.map(\.frame) != frames {
            for panel in masks { panel.orderOut(nil) }
            masks = frames.map { frame in
                let panel = makePanel(frame: frame, level: Self.maskLevel, clickable: false)
                let view = DesktopMaskView(frame: CGRect(origin: .zero, size: frame.size))
                view.wantsLayer = true
                panel.contentView = view
                return panel
            }
        }
        for panel in masks {
            let frame = panel.frame
            let local = regions.compactMap { region -> FocusDesktop.MaskRegion? in
                let window = region.frame
                let inPanel = CGRect(x: window.minX - frame.minX,
                                     y: primary.frame.maxY - window.maxY - frame.minY,
                                     width: window.width, height: window.height)
                guard inPanel.intersects(CGRect(origin: .zero, size: frame.size)) else { return nil }
                return FocusDesktop.MaskRegion(frame: inPanel, revealsApp: region.revealsApp)
            }
            (panel.contentView as? DesktopMaskView)?.regions = local
            if !panel.isVisible { panel.orderFrontRegardless() }
        }

        let selectedScreen = workWindow.flatMap { window in
            let point = CGPoint(x: window.midX, y: primary.frame.maxY - window.midY)
            return screens.first { $0.frame.contains(point) }
        }
        let screen = selectedScreen ?? hud?.screen ?? NSScreen.main ?? primary
        let snapshot = HUDState.Snapshot(apps: apps, frontID: frontID, seconds: seconds, status: status, counting: counting)
        if snapshot != state.snapshot { state.snapshot = snapshot }
        let frame = NSRect(x: screen.visibleFrame.maxX - hudWidth - 16, y: screen.visibleFrame.minY + 16,
                           width: hudWidth, height: state.height)
        let panel: NSPanel
        if let hud {
            panel = hud
        } else {
            panel = makePanel(frame: frame, level: NSWindow.Level(rawValue: Self.maskLevel.rawValue + 1), clickable: true)
            panel.contentView = HUDHostingView(rootView: HUDView(state: state, width: hudWidth,
                switchApp: { [weak self] in self?.onSwitch($0) },
                end: { [weak self] in self?.onEnd() }))
            hud = panel
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        hud?.orderOut(nil)
        for panel in masks { panel.orderOut(nil) }
    }

    func reset() {
        hide()
        hud = nil
        masks.removeAll()
        state.mode = .timer
    }

    private func makePanel(frame: CGRect, level: NSWindow.Level, clickable: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = level
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = !clickable
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasShadow = clickable
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}
