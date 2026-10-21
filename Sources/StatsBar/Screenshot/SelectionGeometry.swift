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
        let below = selection.maxY + 10
        let above = selection.minY - size.height - 10
        let y: CGFloat
        if below + size.height <= bounds.maxY - 8 { y = below }
        else if above >= bounds.minY + 8 { y = above }
        else { y = selection.maxY - size.height - 10 }
        return CGRect(x: min(max(selection.maxX - size.width, bounds.minX + 8), bounds.maxX - size.width - 8),
                      y: min(max(y, bounds.minY + 8), bounds.maxY - size.height - 8),
                      width: size.width, height: size.height)
    }
}
