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

    init(tool: AnnotationTool, color: AnnotationColor = .red, size: CGFloat? = nil,
         start: CGPoint, end: CGPoint, text: String = "", redactionMode: AnnotationRedactionMode = .mosaic) {
        id = UUID()
        self.tool = tool
        self.color = color
        self.size = size ?? tool.defaultPoints
        self.start = start
        self.end = end
        self.text = text
        self.redactionMode = redactionMode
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
        if tool == .arrow { return rect.insetBy(dx: -size * 3, dy: -size * 3) }
        return rect
    }

    func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch tool {
        case .arrow:
            return AnnotationGeometry.distance(from: point, toSegmentFrom: start, to: end) <= size / 2 + tolerance
        case .rectangle:
            let band = size / 2 + tolerance
            guard rect.insetBy(dx: -band, dy: -band).contains(point) else { return false }
            let inner = rect.insetBy(dx: band, dy: band)
            return inner.isEmpty || !inner.contains(point)
        case .text, .mosaic:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    func moved(by delta: CGPoint) -> AnnotationObject {
        var copy = self
        copy.start.x += delta.x; copy.start.y += delta.y
        copy.end.x += delta.x; copy.end.y += delta.y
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
