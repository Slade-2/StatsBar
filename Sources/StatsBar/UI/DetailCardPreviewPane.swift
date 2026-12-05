import SwiftUI

private let detailCardPreviewSpaceName = "StatsBar.DetailCardPreview"

/// Popup preview shown on the hardware settings pages: renders the real card
/// views at the popover's width and reorders them by dragging a card past a
/// neighbour's midpoint. The committed order goes back into the same
/// `CardPreferences` the popover renders from.
struct DetailCardPreviewPane<Card: DetailCard, Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let visibleCards: [Card]
    let headerTitle: String?
    let headerSymbol: String?
    let headerAccent: Color?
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
        headerTitle: String? = nil,
        headerSymbol: String? = nil,
        headerAccent: Color? = nil,
        onCommitOrder: @escaping ([Card]) -> Void,
        @ViewBuilder content: @escaping (Card) -> Content
    ) {
        self.visibleCards = visibleCards
        self.headerTitle = headerTitle
        self.headerSymbol = headerSymbol
        self.headerAccent = headerAccent
        self.onCommitOrder = onCommitOrder
        self.content = content
        _order = State(initialValue: visibleCards)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let headerTitle, let headerSymbol, let headerAccent {
                PopoverHeaderBar(
                    title: headerTitle,
                    symbolName: headerSymbol,
                    accent: headerAccent
                ) {
                    Text("实时预览")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .recessedGlassWell(cornerRadius: GlassRadius.pill)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(order, id: \.id) { card in
                    cardRow(card)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, headerTitle == nil ? 14 : 4)
            .padding(.bottom, 12)
            .coordinateSpace(.named(detailCardPreviewSpaceName))

            if headerTitle != nil {
                VStack(spacing: 0) {
                    GlassSectionDivider()
                        .padding(.horizontal, 14)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(GlassPalette.memoryAccent(for: colorScheme))
                            .frame(width: 6, height: 6)
                        Text("每秒实时刷新")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "gearshape")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                        Image(systemName: "power")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(width: 330, alignment: .leading)
        .background(alignment: .top) {
            if let headerAccent {
                LinearGradient(
                    colors: [
                        headerAccent.opacity(colorScheme == .dark ? 0.11 : 0.07),
                        headerAccent.opacity(0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 84)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: GlassRadius.popover, style: .continuous))
        .liquidGlassChrome(
            in: RoundedRectangle(cornerRadius: GlassRadius.popover, style: .continuous),
            style: .regular,
            shadowRadius: 16
        )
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
        let isDragging = draggingCardID == card.rawValue
        return content(card)
            .frame(height: draggingCardID == nil ? nil : dragFrames[card.rawValue]?.height)
            .scaleEffect(isDragging ? 1.02 : 1)
            .overlay {
                if isDragging {
                    RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
                }
            }
            .shadow(
                color: .black.opacity(isDragging ? 0.30 : 0),
                radius: 12,
                y: 5
            )
            .offset(y: dragOffset(for: card))
            // The dragged row jumps to its new layout slot with an equal and
            // opposite offset; only its pointer translation remains visible.
            .transaction { transaction in
                if isDragging {
                    transaction.animation = nil
                }
            }
            .background(cardFrameReporter(for: card))
            .zIndex(isDragging ? 1 : 0)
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
