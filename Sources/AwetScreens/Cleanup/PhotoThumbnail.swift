import AppKit
import AwetUI
@preconcurrency import QuickLookThumbnailing
import SwiftUI

/// The picture of a file, made by Quick Look. Demo files do not exist, so they show the drawing of the design.
struct PhotoThumbnail: View {
    let url: URL
    let size: CGSize
    let sample: (group: Int, shot: Int)
    @State private var image: NSImage?
    @State private var failed = false

    init(url: URL, size: CGSize, sample: (Int, Int)) {
        self.url = url
        self.size = size
        self.sample = sample
    }

    private var isSample: Bool { url.path.hasPrefix("/demo/") }

    var body: some View {
        Group {
            if isSample {
                SampleArt(group: sample.group, shot: sample.shot)
            } else if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.idle
                    if failed { Icon(.image, size: 30) } else { Spinner() }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        guard !isSample else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        let made: NSImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    done.resume(returning: representation?.nsImage)
                }
            }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
        guard !Task.isCancelled else { return }
        image = made
        failed = made == nil
    }
}

/// The landscape of the approved design: a sun and two hills.
struct SampleArt: View {
    let group: Int
    let shot: Int

    static func group(_ name: String) -> Int { ["Pantai.heic", "Gunung.heic", "Senja.heic"].firstIndex(of: name) ?? 0 }

    var body: some View {
        Canvas { context, size in
            let k = group % 3, j = CGFloat(min(shot, 2))
            let sky: [Color] = [.sand1, .water, .sand2]
            let far: [Color] = [.sand3, .waterBack, .sand4]
            let near: [Color] = [.sand5, Color(.sRGB, red: 11 / 255, green: 96 / 255, blue: 102 / 255), .waterBack]
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(sky[k]))
            let sun = CGRect(x: 22 + j * 9, y: 16, width: 26, height: 26)
            context.fill(Path(ellipseIn: sun), with: .color(k == 1 ? .onTank : .float))
            context.fill(hill(size, top: 50 - j * 3, amplitude: 10, flipped: false), with: .color(far[k]))
            context.fill(hill(size, top: 72 - j * 2, amplitude: 7, flipped: true), with: .color(near[k]))
        }
        .accessibilityHidden(true)
    }

    private func hill(_ size: CGSize, top: CGFloat, amplitude: CGFloat, flipped: Bool) -> Path {
        let step = size.width / 4, line = top + amplitude
        var path = Path()
        path.move(to: CGPoint(x: 0, y: line))
        for i in 0..<4 {
            let bend: CGFloat = (i % 2 == 1) != flipped ? amplitude : -amplitude
            let x = CGFloat(i) * step
            path.addCurve(
                to: CGPoint(x: x + step, y: line), control1: CGPoint(x: x + step * 0.36, y: line + bend),
                control2: CGPoint(x: x + step * 0.64, y: line + bend))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: size.height))
        path.closeSubpath()
        return path
    }
}
