import Foundation

/// What build is installed, so the owner can tell us exactly what he's running.
enum BuildInfo {
    private static func info(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "?"
    }

    static var version: String { info("CFBundleShortVersionString") }
    static var build: String { info("CFBundleVersion") }
    static var gitSHA: String { info("PIWGitSHA") }

    static var arch: String {
        #if arch(x86_64)
        return "x86_64"
        #elseif arch(arm64)
        return "arm64"
        #else
        return "unknown"
        #endif
    }

    static var osVersion: String { ProcessInfo.processInfo.operatingSystemVersionString }

    static var summary: String {
        "Version \(version) (build \(build)) · commit \(gitSHA) · \(arch) · macOS \(osVersion)"
    }
}
