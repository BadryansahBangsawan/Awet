import AwetCore
import CoreGraphics
import Foundation

/// Which place belongs on which display, in global points. Pure arithmetic.
enum WindowMath {
    /// The layout made for exactly these displays, else the one that shares most of them. The later one wins a tie.
    static func best(of layouts: [WindowLayout], for displays: [DisplayInfo]) -> WindowLayout? {
        let now = Set(displays.map(\.reference.id))
        func fit(_ layout: WindowLayout) -> (Int, Int, Int) {
            let ids = Set(layout.displays.map(\.id))
            return (ids == now ? 1 : 0, ids.intersection(now).count, -ids.subtracting(now).count)
        }
        return layouts.reversed().filter { !$0.places.isEmpty }.max { fit($0) < fit($1) }
    }

    static func target(of place: WindowPlace, on displays: [DisplayInfo]) -> CGRect? {
        guard let main = displays.first(where: \.isMain) ?? displays.first else { return nil }
        guard let own = displays.first(where: { $0.reference.id == place.displayID }) else {
            return fitted(place.frame.offsetBy(dx: main.frame.minX, dy: main.frame.minY), into: main.usable)
        }
        let frame = place.frame.offsetBy(dx: own.frame.minX, dy: own.frame.minY)
        // On its own display the place is kept as it was, even partly off the edge, unless it could not be reached.
        return own.frame.intersection(frame).width >= 40 && own.frame.intersection(frame).height >= 40 ? frame : fitted(frame, into: own.usable)
    }

    static func fitted(_ frame: CGRect, into area: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
        return CGRect(
            x: min(max(frame.minX, area.minX), area.maxX - size.width), y: min(max(frame.minY, area.minY), area.maxY - size.height),
            width: size.width, height: size.height)
    }

    static func display(of frame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        func shared(_ display: DisplayInfo) -> CGFloat {
            let part = display.frame.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        return displays.max { shared($0) < shared($1) }
    }

    static func isThere(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// Same title first, then the order of the windows.
    static func pair(_ places: [WindowPlace], with windows: [WindowInfo]) -> [(WindowPlace, WindowInfo)] {
        var free = windows, pairs: [(Int, WindowPlace, WindowInfo)] = [], rest: [(Int, WindowPlace)] = []
        for (order, place) in places.enumerated() {
            if let title = place.title, !title.isEmpty, let i = free.firstIndex(where: { $0.title == title }) {
                pairs.append((order, place, free.remove(at: i)))
            } else { rest.append((order, place)) }
        }
        for ((order, place), window) in zip(rest, free) { pairs.append((order, place, window)) }
        return pairs.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
    }
}

struct WindowPlacer: Sendable {
    let windows: any WindowControl
    let survey: any Surveying
    let clock: any SetupClock

    /// - Parameter running: the processes of the apps that are open now.
    func restore(_ layouts: [WindowLayout], running: [RunningApp]) async -> SetupReport.Windows {
        let displays = await survey.displays()
        guard let layout = WindowMath.best(of: layouts, for: displays) else { return .nothingToPlace }
        var placed = 0
        for (id, places) in Dictionary(grouping: layout.places, by: { $0.app.bundleID.lowercased() }).sorted(by: { $0.key < $1.key }) {
            guard !Task.isCancelled else { break }
            guard let pid = running.first(where: { $0.app.bundleID.lowercased() == id })?.pid else { continue }
            for (place, window) in WindowMath.pair(places, with: await waitForWindows(of: pid, count: places.count)) {
                guard let target = WindowMath.target(of: place, on: displays) else { continue }
                if await move(window, of: pid, to: target) { placed += 1 }
            }
        }
        return .placed(placed, of: layout.places.count)
    }

    private func move(_ window: WindowInfo, of pid: Int32, to target: CGRect) async -> Bool {
        // A second go helps when the app moved itself after opening, or the first display limited the size.
        for _ in 0..<3 where !Task.isCancelled {
            if let frame = await windows.move(window, of: pid, to: target), WindowMath.isThere(frame, target) { return true }
            await clock.sleep(0.1)
        }
        return false
    }

    /// The first window of an app often comes after the app says it is ready.
    private func waitForWindows(of pid: Int32, count: Int) async -> [WindowInfo] {
        var found = await windows.windows(of: pid), waited = 0.0
        while found.count < count, waited < (found.isEmpty ? 5 : 1.5), !Task.isCancelled {
            await clock.sleep(0.25)
            waited += 0.25
            found = await windows.windows(of: pid)
        }
        return found
    }

    func capture(_ apps: [RunningApp]) async -> WindowLayout {
        let displays = await survey.displays()
        var places: [WindowPlace] = []
        for running in apps {
            for window in await windows.windows(of: running.pid) {
                guard let display = WindowMath.display(of: window.frame, in: displays) else { continue }
                places.append(WindowPlace(
                    app: running.app, title: window.title.isEmpty ? nil : window.title, displayID: display.reference.id,
                    frame: window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)))
            }
        }
        return WindowLayout(displays: displays.map(\.reference), places: places)
    }
}
