import CoreGraphics

/// Where the popups of a hovered row go. They form one group beside the column with
/// that row. Seen from the pointer, the card comes first and the words that explain it
/// right behind. A column on the right therefore opens the mirror image of one on the left.
/// All coordinates are on screen, with y pointing up.
struct HoverPlace {
    static let gap: CGFloat = 6
    private static let margin: CGFloat = 5
    let source: CGRect
    let area: CGRect
    let toRight: Bool
    private let card: CGSize
    private let inGame: Bool
    private let far: CGFloat // the last place the group may reach

    /// `other` is the second sidebar, which should stay visible. `card` is the place of a single face.
    init(source: CGRect, area: CGRect, other: CGRect? = nil, card: CGSize, inGame: Bool, prefersRight: Bool) {
        self.source = source
        self.area = area
        self.card = card
        self.inGame = inGame
        let left = source.minX-Self.gap-area.minX-Self.margin, right = area.maxX-Self.margin-source.maxX-Self.gap
        // In the main window, stay over its other column if a card and a list fit there.
        let enough = inGame ? .infinity : card.width+Self.gap+240
        let toRight = (prefersRight ? right : left) >= enough || abs(left-right) < 1 ? prefersRight : right > left
        self.toRight = toRight
        var far = toRight ? area.maxX-Self.margin : area.minX+Self.margin
        let near = toRight ? source.maxX+Self.gap+card.width : source.minX-Self.gap-card.width
        // Room for the uses of a card and two columns of faces.
        func keep(_ edge: CGFloat) { if abs(edge-near) >= 600, abs(edge-near) < abs(far-near) { far = edge } }
        if let other { keep(toRight ? other.minX-Self.gap : other.maxX+Self.gap) }
        self.far = far
    }

    /// The widest list that fits on the screen at all, behind its card.
    var widest: CGFloat { area.width-card.width-Self.gap-2*Self.margin }
    /// The widest list that fits between the card and the far end.
    var room: CGFloat { (toRight ? far-source.maxX : source.minX-far)-card.width-2*Self.gap }

    /// The list goes behind the card, and the card always stands right beside its row. Both
    /// form one block with a common top edge, or a common bottom edge at the end of the screen.
    /// With too little room on this side, it covers some of the column instead of falling apart.
    func list(_ size: CGSize, row: CGRect) -> CGRect {
        let x = toRight ? min(source.maxX+2*Self.gap+card.width,area.maxX-Self.margin-size.width)
            : max(source.minX-2*Self.gap-card.width-size.width,area.minX+Self.margin)
        let top = level(card.height,row.midY)+card.height
        return CGRect(origin:CGPoint(x:x,y:max(area.minY+Self.margin,top-size.height)),size:size)
    }
    /// The card between the column and its list. On its own, it is level with the row as well.
    func face(_ size: CGSize, row: CGRect, list: CGRect?) -> CGRect {
        guard let list else {
            let x = toRight ? source.maxX+Self.gap : source.minX-Self.gap-size.width
            return CGRect(origin:CGPoint(x:x,y:level(size.height,row.midY)),size:size)
        }
        let top = list.maxY-size.height, bottom = list.minY
        let y = top >= area.minY+Self.margin && isBeside(top,size.height,row) ? top
            : isBeside(bottom,size.height,row) && bottom+size.height <= area.maxY-Self.margin ? bottom : level(size.height,row.midY)
        return CGRect(origin:CGPoint(x:toRight ? list.minX-Self.gap-size.width : list.maxX+Self.gap,y:y),size:size)
    }
    /// Room for the faces of one use. In the main window, they take the place of the card and
    /// cover its column. In a match, they go on beyond the overview if enough of them fit there.
    func field(beside list: CGRect, wanted: CGFloat) -> (width: CGFloat, beyond: Bool) {
        let here = toRight ? list.minX-Self.gap-area.minX-Self.margin : area.maxX-Self.margin-list.maxX-Self.gap
        let beyond = toRight ? far-list.maxX-Self.gap : list.minX-Self.gap-far
        return inGame && beyond >= min(wanted,here) ? (beyond,true) : (here,false)
    }
    /// `line` is the one in the overview that they belong to.
    func faces(_ size: CGSize, beside list: CGRect, line: CGRect, beyond: Bool) -> CGRect {
        let x = beyond == toRight ? list.maxX+Self.gap : list.minX-Self.gap-size.width
        return CGRect(origin:CGPoint(x:x,y:beside(size.height,top:list.maxY,level:line.midY)),size:size)
    }

    /// Whether something at this height has the whole line of the row next to it.
    private func isBeside(_ y: CGFloat, _ height: CGFloat, _ row: CGRect) -> Bool {
        let half = min(row.height,height)/2
        return y <= row.midY-half+0.01 && y+height >= row.midY+half-0.01
    }
    private func level(_ height: CGFloat, _ middle: CGFloat) -> CGFloat {
        max(area.minY+Self.margin,min(area.maxY-height-Self.margin,middle-height/2))
    }
    /// The same top edge as its neighbour, but also at the height where the pointer comes over.
    private func beside(_ height: CGFloat, top: CGFloat, level: CGFloat) -> CGFloat {
        let reach = min(40,height/2)
        let y = max(min(top-height,level-reach),level+reach-height)
        return max(area.minY+Self.margin,min(area.maxY-height-Self.margin,y))
    }

    /// Whether a pointer that moved from `old` to `new` is on its way to `goal`,
    /// which it reaches from the side.
    static func heads(from old: CGPoint, to new: CGPoint, for goal: CGRect) -> Bool {
        let dx = new.x-old.x
        let edge: CGFloat
        if new.x < goal.minX, dx > 2 { edge = goal.minX } else if new.x > goal.maxX, dx < -2 { edge = goal.maxX } else { return false }
        let y = new.y+(new.y-old.y)/dx*(edge-new.x)
        return y > goal.minY-24 && y < goal.maxY+24
    }
}
