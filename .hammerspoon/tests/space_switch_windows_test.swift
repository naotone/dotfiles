import CoreGraphics
import Foundation

@main
enum SpaceSwitchWindowsTests {
    static func main() {
        func window(_ number: CGWindowID, pid: pid_t = 42, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [
                kCGWindowNumber as String: NSNumber(value: number),
                kCGWindowOwnerPID as String: NSNumber(value: pid),
                kCGWindowLayer as String: NSNumber(value: layer),
                kCGWindowAlpha as String: NSNumber(value: alpha),
                kCGWindowIsOnscreen as String: false,
            ]
        }

        let windows = [window(31), window(32, pid: 17), window(33, layer: 1), window(34, alpha: 0),
                       window(35), window(31), window(0), [:]]
        precondition(SpaceSwitchWindows.windowIDs(windows, ownedBy: 42) == [31, 35])
        precondition(SpaceSwitchWindows.windowIDs(windows, ownedBy: 17) == [32])
        precondition(SpaceSwitchWindows.windowIDs(windows, ownedBy: 101).isEmpty)
        print("Space switch window metadata tests passed")
    }
}
