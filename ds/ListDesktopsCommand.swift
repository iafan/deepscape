import AppKit

class ListDesktopsCommand: Command {
    let name = "desktops"
    let aliases: [String] = []
    let shortDescription = "List desktops (spaces) across all displays"
    let longDescription = """
        Usage: ds list desktops

        Lists all desktops (spaces) grouped by display.
        """

    func run(arguments: [String]) throws {
        let desktops = WindowQuery.allDesktops()

        if desktops.isEmpty {
            print("No desktops found.")
            return
        }

        // Build display UUID → screen name mapping
        var displayNames: [String: String] = [:]
        for screen in NSScreen.screens {
            if let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
               let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
                let uuidString = CFUUIDCreateString(nil, uuid) as String
                displayNames[uuidString] = screen.localizedName
            }
        }

        // Group by display
        var byDisplay: [(id: String, desktops: [DesktopEntry])] = []
        var seen: Set<String> = []
        for desktop in desktops {
            if !seen.contains(desktop.displayIdentifier) {
                seen.insert(desktop.displayIdentifier)
                byDisplay.append((id: desktop.displayIdentifier, desktops: []))
            }
            byDisplay[byDisplay.count - 1].desktops.append(desktop)
        }

        for (groupIndex, group) in byDisplay.enumerated() {
            if groupIndex > 0 { print("") }
            let name = displayNames[group.id] ?? group.id
            print(name)

            for desktop in group.desktops {
                var tags: [String] = []
                if desktop.isCurrent { tags.append("active") }
                if desktop.isFullscreen { tags.append("fullscreen") }
                let suffix = tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"
                print("    {\(desktop.uuid)} Desktop \(desktop.number)\(suffix)")
            }
        }
    }
}
