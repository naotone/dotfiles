import CoreGraphics
import Foundation

enum SpaceSwitchWindows {
    static func windowIDs(_ windows: [[String: Any]], ownedBy pid: pid_t) -> [CGWindowID] {
        var seen = Set<CGWindowID>()
        return windows.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID,
                  seen.insert(id).inserted else { return nil }
            return id
        }
    }
}

#if !SPACE_SWITCH_TESTS
@main
enum SpaceSwitchWindowIDs {
    static func main() throws {
        guard CommandLine.arguments.count == 2,
              let pid = pid_t(CommandLine.arguments[1]), pid > 0 else {
            fputs("Usage: space-switch-window-ids <pid>\n", stderr)
            Foundation.exit(64)
        }
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            fputs("Cannot read the window list\n", stderr)
            Foundation.exit(1)
        }
        let ids = SpaceSwitchWindows.windowIDs(windows, ownedBy: pid)
        FileHandle.standardOutput.write(try JSONEncoder().encode(ids))
    }
}
#endif
