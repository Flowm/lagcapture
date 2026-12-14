import SwiftUI

@main
struct LagCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            RunsView()
        }
    }
}

enum AppInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    static var deviceModel: String {
        var info = utsname()
        guard uname(&info) == 0 else { return UIDevice.current.model }
        let bytes = withUnsafeBytes(of: &info.machine) { Array($0.prefix { $0 != 0 }) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
