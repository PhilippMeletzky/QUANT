import SwiftUI

extension QColorRGB {
    init?(_ color: Color) {
        guard let sample = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        self.init(byte(sample.redComponent), byte(sample.greenComponent), byte(sample.blueComponent))
    }

    var color: Color { Color(.sRGB, red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }
}

// Preserve sRGB interpolation even when the host cannot render a SwiftUI Canvas.
struct QColorGradientPreview: View {
    let start: QColorRGB
    let end: QColorRGB
    let angle: Double

    var body: some View {
        GeometryReader { proxy in
            Image(nsImage: preview(proxy.size))
        }
    }

    private func preview(_ size: CGSize) -> NSImage {
        let stops = [start.red, start.green, start.blue, 255,
                     end.red, end.green, end.blue, 255].map { CGFloat($0) / 255 }
        let line = QColorRGB.endpoints(angle: angle, size: size)
        return NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let gradient = CGGradient(colorSpace: space, colorComponents: stops,
                                            locations: nil, count: 2) else { return false }
            context.drawLinearGradient(gradient,
                start: CGPoint(x: line.start.x * rect.width, y: line.start.y * rect.height),
                end: CGPoint(x: line.end.x * rect.width, y: line.end.y * rect.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            return true
        }
    }
}

// Keep the canvas anchored to the viewport. Giving it the fractional size of a
// magnified crop would let SwiftUI round the origin separately from hit testing.
struct QColorImageTile: View {
    let image: CGImage
    let orientation: CGAffineTransform
    let viewport: QColorViewport

    var body: some View {
        Canvas { context, _ in
            context.withCGContext { graphics in
                graphics.interpolationQuality = viewport.physicalScale >= 1 ? .none : .high
                graphics.translateBy(x: viewport.frame.midX, y: viewport.frame.midY)
                graphics.scaleBy(x: viewport.scale, y: viewport.scale)
                graphics.concatenate(orientation)
                graphics.scaleBy(x: 1, y: -1)
                let w = CGFloat(image.width), h = CGFloat(image.height)
                graphics.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            }
        }
        .frame(width: viewport.canvas.width, height: viewport.canvas.height)
    }
}
