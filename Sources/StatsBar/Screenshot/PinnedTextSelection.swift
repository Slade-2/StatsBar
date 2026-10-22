import AppKit

struct PinnedTextPosition: Comparable {
    let line: Int
    let character: Int
    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.line == rhs.line ? lhs.character < rhs.character : lhs.line < rhs.line
    }
}

struct PinnedTextSelection {
    var anchor: PinnedTextPosition
    var extent: PinnedTextPosition
    var lower: PinnedTextPosition { min(anchor, extent) }
    var upper: PinnedTextPosition { max(anchor, extent) }
    func contains(_ position: PinnedTextPosition) -> Bool { lower <= position && position <= upper }
}

extension PinnedTextContent {
    /// The pin view is flipped, whereas Vision uses a bottom-left origin.
    static func viewRect(_ box: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + box.minX * bounds.width, y: bounds.minY + (1 - box.maxY) * bounds.height,
               width: box.width * bounds.width, height: box.height * bounds.height)
    }

    func hit(at point: CGPoint, in bounds: CGRect) -> PinnedTextPosition? {
        guard bounds.contains(point) else { return nil }
        var hits: [(position: PinnedTextPosition, whitespace: Bool, distance: CGFloat)] = []
        for (lineIndex, line) in lines.enumerated() {
            for (index, character) in line.characters.enumerated() {
                let rect = Self.viewRect(character.box, in: bounds)
                guard rect.contains(point) else { continue }
                hits.append((PinnedTextPosition(line: lineIndex, character: index), character.text.allSatisfy(\.isWhitespace),
                             hypot(rect.midX - point.x, rect.midY - point.y)))
            }
        }
        // Proportional whitespace fallback boxes can overlap real glyph boxes.
        // Prefer Vision's actual glyph at that point, then the closest center.
        return hits.min {
            if $0.whitespace != $1.whitespace { return !$0.whitespace }
            return $0.distance < $1.distance
        }?.position
    }

    func nearest(to point: CGPoint, in bounds: CGRect) -> PinnedTextPosition? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        func gap(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low - value, value - high, 0) }
        let row = lines.indices.filter { !lines[$0].characters.isEmpty }.min {
            let a = Self.viewRect(lines[$0].box, in: bounds), b = Self.viewRect(lines[$1].box, in: bounds)
            let dyA = gap(point.y, a.minY, a.maxY), dyB = gap(point.y, b.minY, b.maxY)
            if dyA != dyB { return dyA < dyB }
            return gap(point.x, a.minX, a.maxX) < gap(point.x, b.minX, b.maxX)
        }
        guard let row, let character = lines[row].characters.indices.min(by: {
            abs(Self.viewRect(lines[row].characters[$0].box, in: bounds).midX - point.x)
                < abs(Self.viewRect(lines[row].characters[$1].box, in: bounds).midX - point.x)
        }) else { return nil }
        return PinnedTextPosition(line: row, character: character)
    }

    var entireSelection: PinnedTextSelection? {
        guard let first = lines.indices.first(where: { !lines[$0].characters.isEmpty }),
              let last = lines.indices.last(where: { !lines[$0].characters.isEmpty }) else { return nil }
        return PinnedTextSelection(anchor: PinnedTextPosition(line: first, character: 0),
                                   extent: PinnedTextPosition(line: last, character: lines[last].characters.count - 1))
    }

    func text(in selection: PinnedTextSelection) -> String {
        lines.enumerated().compactMap { index, line -> String? in
            guard index >= selection.lower.line, index <= selection.upper.line else { return nil }
            return line.characters.enumerated().filter { selection.contains(PinnedTextPosition(line: index, character: $0.offset)) }
                .map { $0.element.text }.joined()
        }.joined(separator: "\n")
    }

    func rectangles(in selection: PinnedTextSelection, bounds: CGRect) -> [CGRect] {
        lines.enumerated().flatMap { index, line in
            line.characters.enumerated().compactMap { character, value in
                selection.contains(PinnedTextPosition(line: index, character: character)) ? Self.viewRect(value.box, in: bounds) : nil
            }
        }
    }
}
