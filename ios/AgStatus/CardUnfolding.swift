//
//  CardUnfolding.swift
//  AgStatus
//
//  How a card opens into its blocked form, and closes out of it. A blocked
//  card says all of what it waits for and closes with its action, so it is
//  about twice as tall as the same card in any other state. Changed in one
//  frame, that threw everything under it on the list down by the difference,
//  and on the kanban a card stood on its neighbour before it had set off.
//

import SwiftUI

/// A card on its way between its two forms, as a height and nothing else.
///
/// Its words are laid out once, where they will stand, in the update that
/// changes them. What moves is the card's lower edge: the card is as tall as it
/// was, and opens over its words, or closes under them, in the roll's time and
/// on the roll's clock (`ReadingMotion.animation`), so that the word, the
/// colours and the edge arrive together. Everything drawn on the card or under
/// it, its surface, its edge, its mark and its shadow, takes the card's size
/// from here, and so does whatever stands below it on the list and on the
/// stacked board. The kanban's columns keep the whole height from the start
/// (`keepsWholeRoom`).
///
/// Neither height is a number to keep in step. Each is what the card came to
/// when it was last laid out in that form, and a card that has only had one
/// form has nothing to unfold from.
struct Unfolding: Layout {
    /// 1 in the blocked form and 0 in any other. In between, on its way.
    var phase: Double
    let isOpen: Bool
    let heights: CardHeights

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let whole = card.sizeThatFits(Self.offer(proposal.width))
        return CGSize(width: whole.width, height: heights.shown(of: whole.height, isOpen: isOpen, phase: phase))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let offer = Self.offer(bounds.width)
        // Written down here and not where it is measured: a card can be asked
        // for its size at widths it is never drawn at.
        heights.laidOut(card.sizeThatFits(offer).height, isOpen: isOpen)
        card.place(at: bounds.origin, anchor: .topLeading, proposal: offer)
    }

    /// How tall it is when it is there, for the kanban's columns.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard guide == .wholeCard, let card = subviews.first else { return nil }
        return bounds.minY + card.sizeThatFits(Self.offer(bounds.width)).height
    }

    /// Whatever height it is offered, a card takes the one its words need.
    private static func offer(_ width: CGFloat?) -> ProposedViewSize { ProposedViewSize(width: width, height: nil) }
}

/// How tall a card came out in each of its forms, and how far down it its
/// reading stood, the last time it was laid out in it. Behind a lock: SwiftUI
/// may call a Layout off the main thread. An object only to be made once
/// (`SessionCardView.heights`).
final class CardHeights: ObservableObject, @unchecked Sendable {
    /// One of the two, in both forms.
    private struct Pair {
        var open: CGFloat?
        var closed: CGFloat?

        subscript(isOpen: Bool) -> CGFloat? {
            get { isOpen ? open : closed }
            set { if isOpen { open = newValue } else { closed = newValue } }
        }
    }

    private let lock = NSLock()
    private var height = Pair()
    private var reading = Pair()

    func laidOut(_ height: CGFloat, isOpen: Bool) {
        lock.withLock { self.height[isOpen] = height }
    }

    func readingStands(_ top: CGFloat, isOpen: Bool) {
        lock.withLock { reading[isOpen] = top }
    }

    /// How much of `whole`, its height in the form it is in, shows at `phase`.
    func shown(of whole: CGFloat, isOpen: Bool, phase: Double) -> CGFloat {
        guard let other = lock.withLock({ height[!isOpen] }) else { return whole }
        let left = Self.left(isOpen: isOpen, phase: phase)
        return left == 0 ? whole : whole + (other - whole) * left
    }

    /// How far its reading is from where it will stand.
    func readingOffset(isOpen: Bool, phase: Double) -> CGFloat {
        let (here, other) = lock.withLock { (reading[isOpen], reading[!isOpen]) }
        guard let here, let other else { return 0 }
        return (other - here) * Self.left(isOpen: isOpen, phase: phase)
    }

    /// How much of the way into the form it is in is left, and never more than
    /// all of it or less than none. A pass that is drawn, in the middle of an
    /// opening, sets the phase at once, and SwiftUI adds what is left of the
    /// running animation to it all the same.
    static func left(isOpen: Bool, phase: Double) -> CGFloat {
        let left = isOpen ? 1 - phase : phase
        return CGFloat(min(max(left, 0), 1))
    }
}

// MARK: - What both forms draw

/// A blocked card's name is a size larger than any other's. It is laid out in
/// the form it will have, and drawn from the size it had: it grows as the card
/// opens and never jumps.
///
/// On what holds the name in both forms, and not on the name: each form builds
/// a name of its own, and one made new by the change would have nothing to
/// grow from. The name takes its size from here (`growsWithCard`).
struct NameGrowth: ViewModifier, Animatable {
    var phase: Double
    let isOpen: Bool
    /// The size of type in the blocked form over the other's.
    let growth: CGFloat

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        let was = isOpen ? 1 / growth : growth
        content.environment(\.nameScale, 1 + (was - 1) * CardHeights.left(isOpen: isOpen, phase: phase))
    }
}

private struct NameScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

private extension EnvironmentValues {
    /// What a card's name is drawn at, over its own size (`NameGrowth`).
    var nameScale: CGFloat {
        get { self[NameScaleKey.self] }
        set { self[NameScaleKey.self] = newValue }
    }
}

private struct Scaled: ViewModifier {
    @Environment(\.nameScale) private var scale
    @State private var room = NameRoom.Width()

    func body(content: Content) -> some View {
        NameRoom(width: room) { content.modifier(NameSize(scale: scale, room: room)) }
    }
}

/// A name and the width it is offered, which is as far as it may be drawn.
private struct NameRoom: Layout {
    /// Behind a lock, as `CardHeights` is.
    final class Width: @unchecked Sendable {
        private let lock = NSLock()
        private var points: CGFloat = 0

        var offered: CGFloat {
            get { lock.withLock { points } }
            set { lock.withLock { points = newValue } }
        }
    }

    let width: Width

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        width.offered = proposal.width ?? bounds.width
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }

    /// The name's own guides, its first line among them, which its row stands
    /// it by, and none it does not have.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? {
        subviews.first?.dimensions(in: proposal)[explicit: guide].map { bounds.minY + $0 }
    }
}

/// A name at `scale` of its size, about the corner both forms begin it in.
///
/// Never past its room. A card that closes draws its name larger than it is
/// laid out, and a long one ran under the state beside it, or over the line
/// below: as much larger as the width it is offered and the gap under it
/// allow, and no more. A name that fills its room is drawn as it will stand.
private struct NameSize: GeometryEffect {
    let scale: CGFloat
    let room: NameRoom.Width

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard scale != 1, size.width > 0, size.height > 0 else { return ProjectionTransform() }
        let most = min(room.offered / size.width, 1 + Theme.Space.xxs / size.height)
        let drawn = min(scale, max(1, most))
        return ProjectionTransform(CGAffineTransform(scaleX: drawn, y: drawn))
    }
}

/// Off the kanban a blocked card's reading stands on its name's line, a few
/// points under where the others have it (`CardRail`). It goes there as it
/// rolls.
struct ReadingShift: GeometryEffect {
    var phase: Double
    let isOpen: Bool
    let heights: CardHeights

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: heights.readingOffset(isOpen: isOpen, phase: phase)))
    }
}

/// Where a card's lower edge will be once it has unfolded.
private enum WholeCard: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
}

private extension VerticalAlignment {
    static let wholeCard = VerticalAlignment(WholeCard.self)
}

/// Its content in the room it takes once it has unfolded.
private struct WholeRoom: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let size = card.dimensions(in: proposal)
        return CGSize(width: size.width, height: size[VerticalAlignment.wholeCard])
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

extension View {
    /// On a piece of a card that both its forms draw: `change` runs on the
    /// card's own clock, and nothing else about the piece does.
    func unfolds<Change: ViewModifier>(_ change: Change, moves: Bool) -> some View {
        transaction { $0.animation = moves ? ReadingMotion.animation : nil } body: { $0.modifier(change) }
    }

    /// On a card's name, in every form (`NameGrowth`).
    func growsWithCard() -> some View { modifier(Scaled()) }

    /// On a kanban card, outside all that is drawn at its size: the columns
    /// give it the room it is unfolding into from the update on, so that the
    /// cards around it make one move, and it opens on its way there.
    func keepsWholeRoom() -> some View { WholeRoom { self } }
}
