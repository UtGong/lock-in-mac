import AppKit
import CoreGraphics

struct DesktopWindow {
    let pid: pid_t
    let ownerName: String
    let frame: CGRect
    let level: Int

    var isWorkWindow: Bool {
        level == NSWindow.Level.normal.rawValue && frame.width >= 80 && frame.height >= 60
    }

    static func current() -> [DesktopWindow] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? NSNumber,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty,
                  let level = window[kCGWindowLayer as String] as? Int,
                  level >= NSWindow.Level.normal.rawValue,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { return nil }
            return DesktopWindow(pid: pid.int32Value, ownerName: window[kCGWindowOwnerName as String] as? String ?? "",
                                 frame: frame, level: level)
        }
    }
}

struct FocusDesktop {
    struct MaskRegion: Equatable {
        let frame: CGRect
        let revealsApp: Bool
    }

    let windows: [DesktopWindow]
    let allowedOwners: Set<pid_t>
    let lockInPID: pid_t

    func workWindow(for pid: pid_t) -> CGRect? {
        guard allowedOwners.contains(pid) else { return nil }
        return windows.first { $0.pid == pid && $0.isWorkWindow }?.frame
    }

    func allowsPointer(at point: CGPoint, overMenuBar: Bool, allowedAppInFront: Bool) -> Bool {
        for window in windows where window.pid != lockInPID && window.frame.contains(point) {
            if allowedOwners.contains(window.pid) { return true }
            if overMenuBar && window.level == NSWindow.Level.mainMenu.rawValue {
                return allowedAppInFront
            }
            if window.ownerName == "Window Server" { continue }
            return false
        }
        return overMenuBar && allowedAppInFront
    }

    func maskRegions(below level: Int) -> [MaskRegion] {
        // Window Server lists windows from front to back. Draw the mask in reverse
        // so an unselected window that overlaps a selected window stays covered.
        windows.reversed().compactMap { window in
            guard window.pid != lockInPID, window.ownerName != "Window Server", window.level < level else {
                return nil
            }
            return MaskRegion(frame: window.frame, revealsApp: allowedOwners.contains(window.pid))
        }
    }
}
