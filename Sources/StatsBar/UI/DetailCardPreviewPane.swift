import SwiftUI

private let detailCardPreviewSpaceName = "StatsBar.DetailCardPreview"

/// Popup preview shown on the hardware settings pages: renders the real card
/// views at the popover's width and reorders them by dragging a card past a
/// neighbour's midpoint. The committed order goes back into the same
/// `CardPreferences` the popover renders from.
struct DetailCardPreviewPane<Card: DetailCard, Content: View>: View {
    let visibleCards: [Card]
    let onCommitOrder: ([Card]) -> Void

    private let content: (Card) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragGestureActive = false
    @State private var order: [Card] = []
    @State private var frames: [String: CGRect] = [:]
    @State private var draggingCardID: String?
    @State private var dragFrames: [String: CGRect] = [:]
    @State private var dragTranslation: CGFloat = 0

    init(
        visibleCards: [Card],
        onCommitOrder: @escaping ([Card]) -> Void,
        @ViewBuilder content: @escaping (Card) -> Content
    ) {
        self.visibleCards = visibleCards
        self.onCommitOrder = onCommitOrder
        self.content = content
        _order = State(initialValue: visibleCards)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(order, id: \.id) { card in
                cardRow(card)
            }
        }
        .padding(14)
        .frame(width: 330, alignment: .leading)
        .coordinateSpace(.named(detailCardPreviewSpaceName))
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .onChange(of: visibleCards) { _, newValue in
            guard draggingCardID == nil else { return }
            order = newValue
        }
        .onChange(of: dragGestureActive) { _, active in
            // GestureState also resets when the gesture is cancelled, without
            // onEnded. Only that path still has an active card to roll back.
            if !active, draggingCardID != nil {
                finishDrag(commit: false)
            }
        }
        .onDisappear {
            draggingCardID = nil
            dragTranslation = 0
            dragFrames = [:]
            order = visibleCards
        }
    }

    private func cardRow(_ card: Card) -> some View {
        content(card)
            .frame(height: draggingCardID == nil ? nil : dragFrames[card.rawValue]?.height)
            .scaleEffect(draggingCardID == card.rawValue ? 1.01 : 1)
            .shadow(
                color: .black.opacity(draggingCardID == card.rawValue ? 0.28 : 0),
                radius: 8,
                y: 3
            )
            .offset(y: dragOffset(for: card))
            // The dragged row jumps to its new layout slot with an equal and
            // opposite offset; only its pointer translation remains visible.
            .transaction { transaction in
                if draggingCardID == card.rawValue {
                    transaction.animation = nil
                }
            }
            .background(cardFrameReporter(for: card))
            .zIndex(draggingCardID == card.rawValue ? 1 : 0)
            .gesture(reorderGesture(for: card))
            .help("按住上下拖动调整弹窗顺序")
    }

    private var reorderAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85)
    }

    /// Use frozen, untransformed heights to calculate the current logical
    /// slots. Animated presentation frames must never affect crossing tests.
    private var layoutFrames: [String: CGRect] {
        guard draggingCardID != nil else { return frames }
        var result = dragFrames
        var y = dragFrames.values.map(\.minY).min() ?? 14
        for card in order {
            guard var frame = dragFrames[card.rawValue] else { continue }
            frame.origin.y = y
            result[card.rawValue] = frame
            y += frame.height + 10
        }
        return result
    }

    private func dragOffset(for card: Card) -> CGFloat {
        guard draggingCardID == card.rawValue,
              let original = dragFrames[card.rawValue],
              let current = layoutFrames[card.rawValue] else { return 0 }
        return original.minY + dragTranslation - current.minY
    }

    /// Tracks each card's frame in the preview's coordinate space so the drag
    /// can compare the pointer against the neighbours' midlines.
    private func cardFrameReporter(for card: Card) -> some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear {
                    frames[card.rawValue] = proxy.frame(
                        in: .named(detailCardPreviewSpaceName)
                    )
                }
                .onChange(of: proxy.frame(in: .named(detailCardPreviewSpaceName))) {
                    _, frame in
                    frames[card.rawValue] = frame
                }
        }
    }

    private func reorderGesture(for card: Card) -> some Gesture {
        DragGesture(
            minimumDistance: 6,
            coordinateSpace: .named(detailCardPreviewSpaceName)
        )
        .updating($dragGestureActive) { _, active, _ in
            active = true
        }
        .onChanged { value in
            if draggingCardID != card.rawValue {
                dragFrames = frames
                draggingCardID = card.rawValue
            }
            dragTranslation = value.translation.height
            moveCrossedCards(pointerY: value.location.y, draggedCard: card)
        }
        .onEnded { _ in
            finishDrag(commit: true)
        }
    }

    private func finishDrag(commit: Bool) {
        guard draggingCardID != nil else { return }
        withAnimation(reorderAnimation) {
            draggingCardID = nil
            dragTranslation = 0
            dragFrames = [:]
            if !commit {
                order = visibleCards
            }
        }
        if commit {
            onCommitOrder(order)
        }
    }

    private func moveCrossedCards(pointerY: CGFloat, draggedCard card: Card) {
        guard let startIndex = order.firstIndex(of: card) else {
            return
        }
        guard let target = DetailCardOrdering.targetIndex(
            pointerY: pointerY,
            order: order,
            frames: layoutFrames,
            draggedCard: card
        ), target != startIndex else {
            return
        }
        withAnimation(reorderAnimation) {
            let card = order.remove(at: startIndex)
            order.insert(card, at: min(target, order.count))
        }
    }
}

/// Pure ordering logic behind the preview's drag gesture, kept separate so the
/// crossing rules can be measured off screen.
enum DetailCardOrdering {
    /// Index the dragged card should occupy: the card moves down while the
    /// pointer is past the next card's midline and up while it is above the
    /// previous card's midline.
    static func targetIndex<Card: DetailCard>(
        pointerY: CGFloat,
        order: [Card],
        frames: [String: CGRect],
        draggedCard: Card
    ) -> Int? {
        guard order.count > 1,
              let startIndex = order.firstIndex(of: draggedCard) else {
            return nil
        }

        var index = startIndex
        while index + 1 < order.count {
            guard let nextFrame = frames[order[index + 1].rawValue],
                  pointerY > nextFrame.midY else {
                break
            }
            index += 1
        }
        while index > 0 {
            guard let previousFrame = frames[order[index - 1].rawValue],
                  pointerY < previousFrame.midY else {
                break
            }
            index -= 1
        }
        return index
    }
}
