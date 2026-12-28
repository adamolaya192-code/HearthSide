import Foundation

/// Work entirely in AppKit points. The three frames share a common top edge;
/// neither the backing pixel density nor the old saved window origins are inputs.
struct TableLayout {
    let center: CGRect
    let left: CGRect
    let right: CGRect

    init(in bounds: CGRect, zoom: CGFloat) {
        let w = floor(bounds.width), h = floor(bounds.height)
        let margin = round(min(46, max(7, (w-950)*0.055)))
        let gap = round(min(24,max(8,w*0.012)))
        let available = w - 2*(margin+gap)
        // Compact dashboards collapse the history rail first, then the second list.
        let minimum = min(available*0.56, w >= 1160 ? 760 : (w >= 930 ? 540 : 380))
        let room = (available-minimum)/2
        // Preview the size used in a match. The dashboard keeps its own width
        // instead of growing into the space that the narrower sidebars leave.
        let side = floor(min(Self.sidebar(in:bounds,zoom:zoom), room))
        let reserve = max(side, min(room, min(335, max(194,min(w*0.158,h*0.32)))))
        let middle = floor(min(1230, available-2*reserve))
        let height = floor(min(h-18, min(1060,max(h*0.82, min(h*0.92,730)))))
        let x = round(bounds.midX-middle/2)
        let y = round(bounds.midY-height/2)
        center = CGRect(x:x,y:y,width:middle,height:height)
        let pane = min(Self.sidebarHeight(in:bounds,zoom:zoom), y+height-bounds.minY-8)
        let short = min(side, Self.clear(of:bounds))
        left = CGRect(x:x-gap-short,y:y+height-pane,width:short,height:pane)
        right = CGRect(x:x+middle+gap,y:y+height-pane,width:side,height:pane)
    }

    /// The board is laid out for 4:3 and centred, so a wider window has spare
    /// table on both sides. Stay close to that margin while names remain legible.
    private static func sidebar(in area: CGRect, zoom: CGFloat) -> CGFloat {
        let margin = max(0,(area.width-area.height*4/3)/2)
        let natural = min(260,max(180,min(area.width*0.115,margin+area.height*0.05)))
        return max(150,natural*zoom)
    }
    /// The game shows the latest plays in a strip of pictures along the left edge
    /// of the board. This is how wide a sidebar can be without touching them,
    /// measured in a match at 1710 × 1073. Names need a minimum, though.
    private static func clear(of area: CGRect) -> CGFloat {
        let pictures = max(0,(area.width-area.height*4/3)/2)+area.height*0.048
        return max(150,floor(pictures-edge(of:area)-3))
    }
    private static func edge(of area: CGRect) -> CGFloat { round(min(8,max(4,area.width*0.0035))) }
    private static func sidebarHeight(in area: CGRect, zoom: CGFloat) -> CGFloat {
        floor(area.height*min(0.92,0.62*max(1,zoom)))
    }

    /// A live game owns the centre. Keep at least the middle half clear even in
    /// a narrow window, and leave the lower part of both edges to the game.
    static func live(in area: CGRect, zoom: CGFloat, mine: Bool) -> CGRect {
        let gap = edge(of:area)
        let usual = floor(min(area.width*0.24-gap, sidebar(in:area,zoom:zoom)))
        let width = mine ? usual : min(usual, clear(of:area))
        let inset = round(min(44,max(8,area.height*0.045)))
        let height = min(sidebarHeight(in:area,zoom:zoom), floor(area.height-inset-gap))
        return CGRect(x:mine ? area.maxX-gap-width : area.minX+gap,
                      y:area.maxY-inset-height, width:width, height:height)
    }
}

/// Where the user dropped a panel. The top edge is fixed, because the panel's
/// height changes with every card. Horizontally, keep the fraction of available
/// travel so that a panel dragged to the right edge stays flush after resizing.
struct PanelSpot {
    let x: CGFloat
    let top: CGFloat

    init(_ frame: CGRect, in area: CGRect) {
        x = max(0,min(1,(frame.minX-area.minX)/max(1,area.width-frame.width)))
        top = max(0,min(1,(area.maxY-frame.maxY)/max(1,area.height)))
    }
    init?(saved: [Double]?) {
        guard let saved, saved.count == 2 else { return nil }
        x = saved[0]
        top = saved[1]
    }
    var values: [Double] { [x,top] }
    /// Top-left corner in AppKit coordinates.
    func origin(width: CGFloat, in area: CGRect) -> CGPoint {
        CGPoint(x:area.minX+x*(area.width-width),y:area.maxY-top*area.height)
    }
}

struct PanelFormat {
    let width: CGFloat
    let scale: CGFloat
    let height: CGFloat // preferred maximum
    let limit: CGFloat // available down to the bottom edge, for unusually long decks
    let depth: CGFloat // how far down what we played may go
    let preview: Bool
    let snug: Bool // narrower than usual, with the same type

    /// `usual` is the width that the size of the type goes by, if the frame had to be narrower.
    /// `top` is the upper edge if the player has moved the panel.
    init(_ frame: CGRect, in area: CGRect, preview: Bool, usual: CGFloat = 0, top: CGFloat? = nil) {
        self.width = floor(frame.width)
        self.height = floor(frame.height)
        self.limit = max(floor(frame.height),floor(frame.maxY-area.minY-4))
        // In a match, the button for the game's menu is in the corner below, up to 4.4% of the height.
        self.depth = floor((top ?? frame.maxY)-area.minY-(preview ? 8 : max(8,area.height*0.055)))
        self.preview = preview
        self.snug = width < floor(usual)
        self.scale = min(1.32,max(0.66,snug ? min(usual/230,width/172) : width/230))
    }
    var inset: CGFloat { round((snug ? 6 : 9)*scale) }
    var lineWidth: CGFloat { width-2*inset }
    var top: CGFloat { round(55*scale) }
    var record: CGFloat { round(24*scale) }
    var timer: CGFloat { round(30*scale) }
    var damage: CGFloat { round(18*scale) } // each of its two rows
    var footer: CGFloat { round(27*scale) }
    var note: CGFloat { round(24*scale) }
    var recent: CGFloat { round(31*scale) }
    var row: CGFloat { round(33*scale) }
    var empty: CGFloat { 51*scale }
    var gap: CGFloat { round(9*scale) }
    func line(y: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x:inset,y:y,width:lineWidth,height:height)
    }
}
