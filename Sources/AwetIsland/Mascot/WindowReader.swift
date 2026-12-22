import AppKit

/// Reads window bounds only. Titles and contents would need the screen recording permission, so they are never asked for.
enum WindowReader {
    static func boxes(primaryHeight: CGFloat) -> [WindowBox] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0, let id = entry[kCGWindowNumber as String] as? UInt32,
                entry[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            // Panels of Awet itself sit on a higher layer; its main window is a fine place to stand.
            if entry[kCGWindowOwnerPID as String] as? pid_t == own, box.width < Ground.minimumWidth { return nil }
            return WindowBox(id: id, frame: CGRect(x: box.minX, y: primaryHeight - box.maxY, width: box.width, height: box.height))
        }
    }
}
