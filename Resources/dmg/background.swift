// Draws the background of the DMG window, for normal and Retina displays:
//   swift Resources/dmg/background.swift Resources/dmg/background.tiff
import AppKit
import SwiftUI

func color(_ hex: UInt32) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
}

/// The home straight, by day: Finder writes the names of the icons in black. 600 × 400 points.
struct Background: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [color(0xDCE6FF), color(0xF4F6FF)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

            let track = CGRect(x: 0, y: 286, width: size.width, height: 66), lane = track.height / 3
            context.fill(Path(CGRect(x: 0, y: track.maxY, width: size.width, height: size.height - track.maxY)), with: .color(color(0xBDE5C4)))
            context.fill(Path(track), with: .linearGradient(
                Gradient(colors: [color(0x6A85F0), color(0x5470E2)]), startPoint: CGPoint(x: 0, y: track.minY), endPoint: CGPoint(x: 0, y: track.maxY)))
            for index in 0...3 {
                let y = track.minY + Double(index) * lane
                context.fill(Path(CGRect(x: 0, y: y - 0.75, width: size.width, height: 1.5)), with: .color(color(0xF3F4FF).opacity(0.9)))
            }
            // The finish line, below Applications.
            let square = lane / 3
            for row in 0..<9 {
                for column in 0..<3 {
                    let box = CGRect(x: 450 - 1.5 * square + Double(column) * square, y: track.minY + Double(row) * square, width: square, height: square)
                    context.fill(Path(box), with: .color((row + column).isMultiple(of: 2) ? color(0xF3F4FF) : color(0x14162E)))
                }
            }

            var arrow = Path()
            arrow.move(to: CGPoint(x: 252, y: 160))
            arrow.addLine(to: CGPoint(x: 344, y: 160))
            arrow.move(to: CGPoint(x: 326, y: 142))
            arrow.addLine(to: CGPoint(x: 345, y: 160))
            arrow.addLine(to: CGPoint(x: 326, y: 178))
            context.stroke(arrow, with: .color(color(0xFF9E33)), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 600, height: 400)
    }
}

MainActor.assumeIsolated {
    let image = NSImage(size: NSSize(width: 600, height: 400))
    for scale in [1.0, 2.0] {
        let renderer = ImageRenderer(content: Background())
        renderer.scale = scale
        let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
        bitmap.size = image.size
        image.addRepresentation(bitmap)
    }
    let file = URL(fileURLWithPath: CommandLine.arguments[1])
    try! image.tiffRepresentation(using: .lzw, factor: 0)!.write(to: file)
}
