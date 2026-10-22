import AppKit

enum SelectionHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    func resized(_ rect: CGRect, to point: CGPoint, bounds: CGRect) -> CGRect {
        var x1 = rect.minX, x2 = rect.maxX, y1 = rect.minY, y2 = rect.maxY
        switch self {
        case .topLeft, .left, .bottomLeft: x1 = min(max(point.x, bounds.minX), x2 - 1)
        default: break
        }
        switch self {
        case .topRight, .right, .bottomRight: x2 = max(min(point.x, bounds.maxX), x1 + 1)
        default: break
        }
        switch self {
        case .topLeft, .top, .topRight: y1 = min(max(point.y, bounds.minY), y2 - 1)
        default: break
        }
        switch self {
        case .bottomLeft, .bottom, .bottomRight: y2 = max(min(point.y, bounds.maxY), y1 + 1)
        default: break
        }
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

enum SelectionGeometry {
    static func moved(_ rect: CGRect, by delta: CGPoint, bounds: CGRect) -> CGRect {
        CGRect(x: min(max(rect.minX + delta.x, bounds.minX), bounds.maxX - rect.width),
               y: min(max(rect.minY + delta.y, bounds.minY), bounds.maxY - rect.height),
               width: rect.width, height: rect.height)
    }

    static func toolbarFrame(selection: CGRect, size: CGSize, bounds: CGRect) -> CGRect {
        toolbarFrames(selection: selection, primary: size, secondary: nil, bounds: bounds).primary
    }

    static func toolbarFrames(selection: CGRect, primary: CGSize, secondary: CGSize?, bounds: CGRect)
        -> (primary: CGRect, secondary: CGRect?) {
        let gap: CGFloat = 6
        let extra = secondary.map { $0.height + gap } ?? 0
        let total = primary.height + extra
        let below = selection.maxY + 10
        let above = selection.minY - total - 10
        let upward = below + total > bounds.maxY - 8
        let groupY: CGFloat
        if !upward { groupY = below }
        else if above >= bounds.minY + 8 { groupY = above }
        else { groupY = selection.maxY - total - 10 }
        let y = min(max(groupY, bounds.minY + 8), bounds.maxY - total - 8)
        func clampX(_ x: CGFloat, width: CGFloat) -> CGFloat {
            min(max(x, bounds.minX + 8), bounds.maxX - width - 8)
        }
        let x = clampX(selection.maxX - primary.width, width: primary.width)
        let first = CGRect(x: x, y: upward ? y + extra : y, width: primary.width, height: primary.height)
        let second = secondary.map {
            CGRect(x: clampX(x, width: $0.width), y: upward ? y : first.maxY + gap, width: $0.width, height: $0.height)
        }
        return (first, second)
    }
}
