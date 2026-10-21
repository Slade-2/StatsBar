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

    var title: String { ["箭头", "矩形", "文字", "马赛克"][rawValue] }
    var symbol: String { ["arrow.up.right", "rectangle", "textformat", "square.grid.3x3.fill"][rawValue] }
}

enum AnnotationColor: Int, CaseIterable {
    case red, yellow, blue, green, black, white

    var title: String { ["红", "黄", "蓝", "绿", "黑", "白"][rawValue] }
    var nsColor: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.95, green: 0.12, blue: 0.15, alpha: 1)
        case .yellow: return .yellow
        case .blue: return NSColor(srgbRed: 0.05, green: 0.38, blue: 1, alpha: 1)
        case .green: return NSColor(srgbRed: 0.05, green: 0.72, blue: 0.22, alpha: 1)
        case .black: return .black
        case .white: return .white
        }
    }
}

enum AnnotationWeight: Int, CaseIterable {
    case thin, medium, thick

    var title: String { ["细", "中", "粗"][rawValue] }
    var lineWidth: CGFloat { [3, 6, 10][rawValue] }
    var fontSize: CGFloat { [24, 36, 52][rawValue] }
    var mosaicBlock: CGFloat { [40, 64, 96][rawValue] }
}

/// Shotnix's start/end, rectangle and text objects reduced to a value type.
/// All geometry and style sizes are native pixels from the image's top-left.
struct AnnotationObject: Equatable, Identifiable {
    let id: UUID
    var tool: AnnotationTool
    var color: AnnotationColor
    var weight: AnnotationWeight
    var start: CGPoint
    var end: CGPoint
    var text: String

    init(tool: AnnotationTool, color: AnnotationColor = .red, weight: AnnotationWeight = .medium,
         start: CGPoint, end: CGPoint, text: String = "") {
        id = UUID()
        self.tool = tool
        self.color = color
        self.weight = weight
        self.start = start
        self.end = end
        self.text = text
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
            attributes: [.font: NSFont.systemFont(ofSize: weight.fontSize, weight: .semibold)]
        )
        return CGSize(width: max(1, ceil(rect.width)), height: max(1, ceil(rect.height)))
    }

    var bounds: CGRect {
        if tool == .text { return CGRect(origin: start, size: textSize) }
        if tool == .arrow { return rect.insetBy(dx: -weight.lineWidth * 3, dy: -weight.lineWidth * 3) }
        return rect
    }

    func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch tool {
        case .arrow:
            return AnnotationGeometry.distance(from: point, toSegmentFrom: start, to: end) <= weight.lineWidth / 2 + tolerance
        case .rectangle:
            let band = weight.lineWidth / 2 + tolerance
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
