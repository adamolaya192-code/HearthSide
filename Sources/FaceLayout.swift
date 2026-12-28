import CoreGraphics

/// The pictures of printed cards have wide transparent margins. Layouts count only
/// what is visible, and the few cards that are larger reach into the gaps.
enum FaceShape {
    static let image = CGSize(width: 512, height: 776)
    static let box = CGRect(x: 16, y: 36, width: 468, height: 660) // the usual card in there
    static let ratio = box.height / box.width
    static let widest: CGFloat = 240

    /// What a card of this kind fills in there. A single card stands on the table without
    /// any background, so its own edges have to line up with the list next to it.
    static func visible(_ card: Card) -> CGRect {
        let grand = CardDetails.shared.lookup(card)?.rarity == "LEGENDARY" // with the dragon
        func edges(_ left: CGFloat, _ top: CGFloat, _ right: CGFloat, _ bottom: CGFloat) -> CGRect {
            CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        switch card.type {
        case "MINION": return edges(21, grand ? 42 : 66, 468, 692)
        case "SPELL": return edges(33, grand ? 71 : 77, grand ? 509 : 458, 682)
        case "WEAPON": return edges(37, grand ? 45 : 74, 479, 687)
        case "LOCATION": return edges(29, 17, 488, 686)
        case "HERO_POWER": return edges(35, 47, 474, 687)
        case "HERO": return edges(44, 73, 487, 726)
        default: return box
        }
    }
    /// The part of the picture that a single card shows. All kinds have the same width there,
    /// so nothing next to them moves.
    static func slot(_ card: Card) -> CGRect {
        let rect = visible(card)
        return CGRect(x: rect.midX - 226, y: rect.minY, width: 452, height: rect.height)
    }
    /// Its place on screen. `width` is that of the usual card, as in a grid.
    static func size(_ width: CGFloat, _ card: Card) -> CGSize {
        let slot = slot(card), k = width / box.width
        return CGSize(width: ceil(slot.width * k), height: ceil(slot.height * k))
    }
    /// The largest readable card for this screen or game window.
    static func width(in area: CGRect) -> CGFloat { min(widest, floor((area.height - 12) / ratio)) }
}

/// The cards for one use as they are printed. Few of them are shown larger, many on
/// several pages of the same size. Drawing and hit tests share these top-left coordinates.
struct FaceLayout {
    let title: String
    let scale: CGFloat
    let size: CGSize
    let width: CGFloat // of one card
    let pages: [[Card]]
    let inset: CGFloat
    let head: CGFloat
    private let gap: CGFloat
    private let across: Int
    private let full: CGFloat

    private static func base(_ s: CGFloat, _ full: CGFloat) -> CGFloat { min(full, max(150, round(150 * s))) }
    private static func spaces(_ s: CGFloat) -> (inset: CGFloat, gap: CGFloat, head: CGFloat) { (round(11 * s), round(9 * s), round(29 * s)) }
    /// What so many columns take.
    static func width(columns: Int, scale s: CGFloat) -> CGFloat {
        let (inset, gap, _) = spaces(s)
        return CGFloat(columns) * (base(s, .infinity) + gap) - gap + 2 * inset
    }

    /// `full` is the width of a card that is shown on its own.
    init(title: String, cards: [Card], room: CGSize, full: CGFloat, scale s: CGFloat) {
        let (inset, gap, head) = Self.spaces(s), ratio = FaceShape.ratio
        let base = min(Self.base(s, full), floor(room.width - 2 * inset))
        // Four small columns and two slightly larger rows are as much of the board as this may cover.
        let widest = min(room.width, Self.width(columns: 4, scale: s))
        let tallest = min(room.height, head + inset + gap + 2 * 1.14 * base * ratio)
        func fit(_ across: Int, _ down: Int, _ height: CGFloat) -> CGFloat {
            floor(min(full, (widest - 2 * inset + gap) / CGFloat(across) - gap, ((height - head - inset + gap) / CGFloat(down) - gap) / ratio))
        }
        var best: (across: Int, down: Int, width: CGFloat)?
        for across in 1...4 {
            let down = (cards.count + across - 1) / across
            let width = fit(across, max(1, down), tallest)
            if width >= base - 0.5, width > (best?.width ?? 0) + 4 { best = (across, max(1, down), width) }
        }
        if best == nil {
            let across = max(1, min(4, Int((widest - 2 * inset + gap) / (base + gap))))
            // A narrow place gets a third row if the window is high enough.
            let high = across > 2 ? tallest : room.height
            let down = max(1, min(across > 2 ? 2 : 3, Int((high - head - inset + gap) / (base * ratio + gap))))
            best = (across, down, min(base, max(60, fit(across, down, high))))
        }
        let (across, down, width) = best!
        self.title = title
        scale = s
        self.inset = inset
        self.gap = gap
        self.head = head
        self.full = full
        self.across = across
        self.width = width
        pages = stride(from: 0, to: cards.count, by: across * down).map { Array(cards[$0..<min($0 + across * down, cards.count)]) }
        size = CGSize(width: 2 * inset + CGFloat(across) * (width + gap) - gap,
                      height: ceil(head + CGFloat(down) * (width * ratio + gap) - gap + inset))
    }

    func rect(_ i: Int) -> CGRect {
        CGRect(x: inset + CGFloat(i % across) * (width + gap), y: head + CGFloat(i / across) * (width * FaceShape.ratio + gap),
               width: width, height: width * FaceShape.ratio)
    }
    /// Whether a card grows under the pointer.
    var enlarges: Bool { large >= width * 1.12 }
    private var large: CGFloat { min(full, size.width - 8, (size.height - 8) / FaceShape.ratio) }
    /// Around its place, but inside the panel.
    func enlarged(_ i: Int) -> CGRect {
        let rect = rect(i)
        guard enlarges else { return rect }
        let w = large, h = large * FaceShape.ratio
        return CGRect(x: max(4, min(size.width - 4 - w, rect.midX - w / 2)), y: max(4, min(size.height - 4 - h, rect.midY - h / 2)), width: w, height: h)
    }
    /// Without dead space between two cards.
    func hit(_ point: CGPoint, page: Int) -> Int? {
        pages[page].indices.first { rect($0).insetBy(dx: -gap / 2, dy: -gap / 2).contains(point) }
    }
}
