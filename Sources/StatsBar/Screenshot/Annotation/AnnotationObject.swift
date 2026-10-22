/*
MIT License

Copyright (c) 2025 Shotnix Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

// Adapted from OMARVII/Shotnix at 1658678; four-tool subset.
import AppKit

enum AnnotationTool: Int, CaseIterable {
    case arrow, rectangle, text, mosaic

    var title: String { ["箭头", "矩形", "文字", "打码"][rawValue] }
    var symbol: String { ["arrow.up.right", "rectangle", "textformat", "square.grid.3x3.fill"][rawValue] }
}

/// Session colors are sRGB values so custom colors remain value objects in undo snapshots.
struct AnnotationColor: Equatable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? .red
        red = rgb.redComponent; green = rgb.greenComponent; blue = rgb.blueComponent
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    static let red = Self(NSColor(srgbRed: 0.95, green: 0.12, blue: 0.15, alpha: 1))
    static let yellow = Self(NSColor.yellow)
    static let blue = Self(NSColor(srgbRed: 0.05, green: 0.38, blue: 1, alpha: 1))
    static let green = Self(NSColor(srgbRed: 0.05, green: 0.72, blue: 0.22, alpha: 1))
    static let black = Self(NSColor.black)
    static let white = Self(NSColor.white)
    static let presets: [(String, Self)] = [("红", .red), ("黄", .yellow), ("蓝", .blue),
                                           ("绿", .green), ("黑", .black), ("白", .white)]
}

enum AnnotationRedactionMode: Int, CaseIterable {
    case mosaic, blur
    var title: String { self == .mosaic ? "马赛克" : "模糊" }
    var pointRange: ClosedRange<CGFloat> { self == .mosaic ? 2...60 : 1...60 }
}

struct AnnotationStyle {
    var color = AnnotationColor.red
    var points: CGFloat
    var redactionMode = AnnotationRedactionMode.mosaic
}

extension AnnotationTool {
    var defaultPoints: CGFloat { self == .text ? 16 : (self == .mosaic ? 12 : 3) }
    var pointRange: ClosedRange<CGFloat> {
        switch self {
        case .arrow, .rectangle: return 1...20
        case .text: return 8...96
        case .mosaic: return 2...60
        }
    }
}

/// Shotnix's start/end, rectangle and text objects reduced to a value type.
/// All geometry and style sizes are native pixels from the image's top-left.
struct AnnotationObject: Equatable, Identifiable {
    let id: UUID
    var tool: AnnotationTool
    var color: AnnotationColor
    var size: CGFloat
    var start: CGPoint
    var end: CGPoint
    var text: String
    var redactionMode: AnnotationRedactionMode
    var control: CGPoint?

    init(tool: AnnotationTool, color: AnnotationColor = .red, size: CGFloat? = nil,
         start: CGPoint, end: CGPoint, text: String = "", redactionMode: AnnotationRedactionMode = .mosaic, control: CGPoint? = nil) {
        id = UUID()
        self.tool = tool
        self.color = color
        self.size = size ?? tool.defaultPoints
        self.start = start
        self.end = end
        self.text = text
        self.redactionMode = redactionMode
        self.control = control
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    var textSize: CGSize {
        let measured = (text.isEmpty ? " " : text) as NSString
        let rect = measured.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]
        )
        return CGSize(width: max(1, ceil(rect.width)), height: max(1, ceil(rect.height)))
    }

    var bounds: CGRect {
        if tool == .text { return CGRect(origin: start, size: textSize) }
        if tool == .arrow {
            let path = CGMutablePath()
            path.move(to: start); path.addQuadCurve(to: end, control: controlPoint)
            return path.boundingBoxOfPath.insetBy(dx: -size * 3, dy: -size * 3)
        }
        return rect
    }

    func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch tool {
        case .arrow:
            var previous = start
            for step in 1...64 {
                let next = curvePoint(CGFloat(step) / 64)
                if AnnotationGeometry.distance(from: point, toSegmentFrom: previous, to: next) <= size / 2 + tolerance { return true }
                previous = next
            }
            let head = arrowHead
            guard head.count == 3 else { return false }
            let triangle = CGMutablePath()
            triangle.addLines(between: head); triangle.closeSubpath()
            return triangle.contains(point)
        case .rectangle:
            let band = size / 2 + tolerance
            guard rect.insetBy(dx: -band, dy: -band).contains(point) else { return false }
            let inner = rect.insetBy(dx: band, dy: band)
            return inner.isEmpty || !inner.contains(point)
        case .text, .mosaic:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    var controlPoint: CGPoint { control ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }

    func curvePoint(_ t: CGFloat) -> CGPoint {
        let u = 1 - t, c = controlPoint
        return CGPoint(x: u * u * start.x + 2 * u * t * c.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * c.y + t * t * end.y)
    }

    mutating func setCurveMidpoint(_ point: CGPoint) {
        control = CGPoint(x: 2 * point.x - (start.x + end.x) / 2,
                          y: 2 * point.y - (start.y + end.y) / 2)
    }

    /// The two head corners lie on a line normal to the curve's end tangent.
    var arrowHead: [CGPoint] {
        let c = controlPoint
        var dx = end.x - c.x, dy = end.y - c.y
        if hypot(dx, dy) < 0.001 { dx = end.x - start.x; dy = end.y - start.y }
        guard hypot(dx, dy) > 0.001 else { return [] }
        let length = min(size * 5, curveLength * 0.7)
        let angle = atan2(dy, dx), spread: CGFloat = .pi / 6
        return [end,
            CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread)),
            CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))]
    }

    private var curveLength: CGFloat {
        var length: CGFloat = 0, previous = start
        for step in 1...64 {
            let next = curvePoint(CGFloat(step) / 64)
            length += hypot(next.x - previous.x, next.y - previous.y); previous = next
        }
        return length
    }

    /// Trim by arc length so a round shaft cannot protrude beyond the tip.
    var shaftEndParameter: CGFloat {
        let trim = min(size * 5, curveLength * 0.7) * cos(CGFloat.pi / 6)
        var remaining = trim, previous = end
        for step in stride(from: 63, through: 0, by: -1) {
            let next = curvePoint(CGFloat(step) / 64)
            let segment = hypot(next.x - previous.x, next.y - previous.y)
            if segment >= remaining, segment > 0 { return (CGFloat(step + 1) - remaining / segment) / 64 }
            remaining -= segment; previous = next
        }
        return 0
    }

    func moved(by delta: CGPoint) -> AnnotationObject {
        var copy = self
        copy.start.x += delta.x; copy.start.y += delta.y
        copy.end.x += delta.x; copy.end.y += delta.y
        if let control { copy.control = CGPoint(x: control.x + delta.x, y: control.y + delta.y) }
        return copy
    }
}

enum AnnotationGeometry {
    static func distance(from p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
