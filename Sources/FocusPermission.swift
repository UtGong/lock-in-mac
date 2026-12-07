import Foundation

enum FocusPermission {
    case deviceControl
    case eventControl
    case inputMonitoring

    func settingsName(on version: OperatingSystemVersion) -> String {
        if self == .inputMonitoring { return "Input Monitoring" }
        if Self.hasSeparateDeviceControl(on: version) { return "System & App Protection Override" }
        if version.majorVersion == 27 { return "Device Control and Data Access" }
        return "Accessibility"
    }

    func settingsURL(on version: OperatingSystemVersion) -> URL? {
        if self == .inputMonitoring {
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        }
        if Self.hasSeparateDeviceControl(on: version) {
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private static func hasSeparateDeviceControl(on version: OperatingSystemVersion) -> Bool {
        version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
    }
}
