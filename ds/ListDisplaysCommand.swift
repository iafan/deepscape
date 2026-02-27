import AppKit

class ListDisplaysCommand: Command {
    let name = "displays"
    let aliases: [String] = []
    let shortDescription = "List connected displays"
    let longDescription = """
        Usage: ds list displays

        Lists all connected displays with resolution and position.
        """

    func run(arguments: [String]) throws {
        let screens = NSScreen.screens

        if screens.isEmpty {
            print("No displays found.")
            return
        }

        for (index, screen) in screens.enumerated() {
            let frame = screen.frame
            let visible = screen.visibleFrame
            let backing = screen.backingScaleFactor
            let pixelW = Int(frame.width * backing)
            let pixelH = Int(frame.height * backing)
            let name = screen.localizedName
            let isMain = (index == 0)
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            var uuidString = ""
            if let displayID,
               let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
                uuidString = CFUUIDCreateString(nil, uuid) as String
            }

            print("{\(displayID ?? 0)} \(name)\(isMain ? " (main)" : "")")
            print("    uuid: \(uuidString)")
            print("    \(Int(frame.width))x\(Int(frame.height)) @ \(Int(backing))x (\(pixelW)x\(pixelH) px)")
            print("    origin: (\(Int(frame.origin.x)), \(Int(frame.origin.y)))")
            print("    visible: \(Int(visible.width))x\(Int(visible.height)) at (\(Int(visible.origin.x)), \(Int(visible.origin.y)))")
            if index < screens.count - 1 { print("") }
        }
    }
}
