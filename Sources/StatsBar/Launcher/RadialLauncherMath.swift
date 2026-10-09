import SwiftUI

enum RadialLauncherMath {
    static func getSliceMath(index: Int, total: Int) -> (start: Double, end: Double, mid: Double) {
        let sliceAngle = 360.0 / Double(max(total, 1))
        // Shift by -90 so index 0 is exactly at 12 o'clock
        let start = -90.0 - (sliceAngle / 2.0) + (Double(index) * sliceAngle)
        let end = start + sliceAngle
        let mid = start + (sliceAngle / 2.0)
        return (start, end, mid)
    }

    static func activeIndex(for point: CGPoint, in size: CGSize, innerRadius: CGFloat, outerRadius: CGFloat, total: Int) -> Int? {
        guard total > 0 else { return nil }

        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)

        // Check if inside the ring
        guard distance >= innerRadius, distance <= outerRadius else { return nil }

        // Calculate angle (SwiftUI Y points down, so atan2 matches clockwise visually)
        var angle = atan2(dy, dx) * 180.0 / .pi
        if angle < 0 { angle += 360 }

        // Shift coordinates so 12 o'clock is 0, matching our drawing logic
        var shifted = angle + 90
        if shifted >= 360 { shifted -= 360 }

        let sliceAngle = 360.0 / Double(total)
        var testAngle = shifted + (sliceAngle / 2.0)
        if testAngle >= 360 { testAngle -= 360 }

        return Int(testAngle / sliceAngle) % total
    }
}

nonisolated struct PieSliceShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    var innerRadius: CGFloat
    var outerRadius: CGFloat
    let gap: Double = 1.5 // gap between slices

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(startDegrees, endDegrees) }
        set {
            startDegrees = newValue.first
            endDegrees = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()

        let start = Angle(degrees: startDegrees + gap)
        let end = Angle(degrees: endDegrees - gap)

        path.addArc(center: center, radius: outerRadius, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: innerRadius, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}
