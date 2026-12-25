import Foundation

/// Whether a WOFF2 file from anywhere can be opened on this Mac.
///
/// The system does the unpacking, and its Brotli decoder used to have a flaw that a
/// file made for the purpose can exploit (CVE-2026-111497). Each generation of macOS
/// got the fix in an update of its own, so one lowest version would not do: 26.7.2
/// comes after 15.8.3 and still has the flaw. None is known for macOS 14.
///
/// This is about files that come in. Writing WOFF2 is safe everywhere, including the
/// check afterwards, which only unpacks what was packed a moment before.
enum WOFF2Reading {
    static let isSafe = isSafe(on: ProcessInfo.processInfo.operatingSystemVersion)

    static func isSafe(on system: OperatingSystemVersion) -> Bool {
        let update = (system.minorVersion, system.patchVersion)
        return switch system.majorVersion {
        case 15:    update >= (8, 3)
        case 26:    update >= (7, 3)
        case 27:    update >= (2, 1)
        case 28...: true
        default:    false
        }
    }
}
