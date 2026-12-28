import SwiftUI

extension Color {
    init(hex: Int) {
        self.init(red:Double(hex >> 16 & 255)/255,green:Double(hex >> 8 & 255)/255,blue:Double(hex & 255)/255)
    }
}

enum Ink {
    static let bg = Color(hex:0x14151a)
    static let rail = Color(hex:0x191b21)
    static let tile = Color(hex:0x202229)
    static let stroke = Color(hex:0xe7b778).opacity(0.25)
    static let text = Color(hex:0xf1ede4)
    static let dim = Color(hex:0xadaeb5)
    static let aqua = Color(hex:0x7ccdb8)
    static let gold = Color(hex:0xe8c58b)
    static let bronze = Color(hex:0xa37c49)
    static let coral = Color(hex:0xe59481)
    static let metal = LinearGradient(colors:[Color(hex:0xffe4ab), Color(hex:0xbb8143), Color(hex:0x6c452c),
                                              Color(hex:0xe9b66f), Color(hex:0x916136)],startPoint:.topLeading,endPoint:.bottomTrailing)
    static let foil = LinearGradient(colors:[Color(hex:0xfff6dc),Color(hex:0xecd1a0),Color(hex:0xd2ab73)],
                                     startPoint:.top,endPoint:.bottom)
    static func title(_ size:CGFloat) -> Font { .custom("STSongti-SC-Black",size:size) }
    static func number(_ size:CGFloat) -> Font { .custom("Georgia-Bold",size:size) }
}
extension MatchOutcome {
    var color: Color {
        switch self {
        case .won, .playing: return Ink.aqua
        case .lost: return Ink.coral
        case .tied: return Ink.gold
        default: return Ink.dim
        }
    }
}

/// Chamfered plate with an inset perimeter, shared between panels and controls.
struct Plate: InsettableShape {
    var cut: CGFloat = 6
    private var amount: CGFloat = 0
    init(_ cut: CGFloat = 6) { self.cut = cut }
    func inset(by amount: CGFloat) -> Plate {
        var result = self
        result.amount += amount
        return result
    }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx:amount,dy:amount)
        let c = max(0,min(cut-amount*0.58,r.width/2,r.height/2))
        let (l,t,x,y) = (r.minX,r.minY,r.maxX,r.maxY)
        var path = Path()
        path.addLines([.init(x:l+c,y:t),.init(x:x-c,y:t),.init(x:x,y:t+c),.init(x:x,y:y-c),
                       .init(x:x-c,y:y),.init(x:l+c,y:y),.init(x:l,y:y-c),.init(x:l,y:t+c)])
        path.closeSubpath()
        return path
    }
}

struct EmpireArt: View {
    private static let painting = Bundle.main.url(forResource:"Empire",withExtension:"png").flatMap(NSImage.init(contentsOf:))
    var body: some View {
        if let image = Self.painting {
            Image(nsImage:image).resizable().scaledToFit()
                .saturation(0.42).opacity(0.62)
                .mask(LinearGradient(colors:[.clear,.black,.black,.clear],startPoint:.leading,endPoint:.trailing))
                .accessibilityHidden(true)
        }
    }
}

struct BrassRule: View {
    var focal = false
    var body: some View {
        Rectangle().fill(LinearGradient(colors:[Ink.bronze.opacity(0.2),Ink.gold.opacity(0.32),Ink.bronze.opacity(0.2)],
                                        startPoint:.leading,endPoint:.trailing)).frame(height:1)
            .overlay {
                if focal {
                    Rectangle().fill(Ink.metal).frame(width:5,height:5)
                        .overlay(Rectangle().stroke(.black.opacity(0.6),lineWidth:0.5)).rotationEffect(.degrees(45))
                }
            }.accessibilityHidden(true)
    }
}

struct ToolButton: ButtonStyle {
    var strong = false
    func makeBody(configuration: Configuration) -> some View {
        let top = strong ? Color(hex:0xeed2a1) : Color(hex:0x2d2d33)
        let bottom = strong ? Color(hex:0xc9a16e) : Color(hex:0x242429)
        return configuration.label.font(.system(size:12,weight:.semibold)).lineLimit(1)
            .padding(.horizontal,11).frame(height:30)
            .foregroundStyle(strong ? Ink.bg : Ink.text)
            .background(LinearGradient(colors:[top,bottom],startPoint:.top,endPoint:.bottom),in:Plate(4))
            .overlay(Plate(4).strokeBorder(Ink.gold.opacity(strong ? 0.50 : 0.16),lineWidth:0.75))
            .brightness(configuration.isPressed ? -0.13 : 0)
            .contentShape(Plate(4))
    }
}

struct Kicker: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.09),in:Plate(4))
            .overlay(Plate(4).strokeBorder(color.opacity(0.38),lineWidth:0.7))
    }
}

extension View {
    func imperialFrame(scale s:CGFloat, opacity: Double, unlocked: Bool) -> some View {
        let plate = RoundedRectangle(cornerRadius:10*s,style:.continuous)
        return self.background(LinearGradient(colors:[Ink.tile,Ink.bg,Ink.rail],
                                             startPoint:.top,endPoint:.bottom).opacity(opacity))
            .clipShape(plate)
            .overlay(plate.strokeBorder(Ink.gold.opacity(unlocked ? 0.52 : 0.26),lineWidth:1))
    }
    /// Recessed column of the main window.
    func well() -> some View {
        self.padding(.horizontal,10).padding(.top,12).padding(.bottom,6)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Ink.rail,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Ink.stroke,lineWidth:0.7))
    }
    func sheetChrome() -> some View {
        self.background(LinearGradient(colors:[Ink.tile,Ink.bg,Ink.rail],startPoint:.topLeading,endPoint:.bottomTrailing))
            .overlay(alignment:.top){ BrassRule(focal:true).padding(.horizontal,20).padding(.top,7) }
            .foregroundStyle(Ink.text).tint(Ink.gold)
    }
}

/// Use the same top edge as the first hover slot.
struct PanelHeader: View {
    let title: String
    let count: String
    let subtitle: String
    let hand: Int
    let unlocked: Bool
    let format: PanelFormat
    var body: some View {
        let s = format.scale
        VStack(spacing:0) {
            HStack(spacing:0) {
                Text(title).font(Ink.title(16*s)).tracking(0.4*s)
                Spacer()
                Text(count).font(.system(size:14*s,weight:.heavy,design:.rounded)).monospacedDigit()
            }.foregroundStyle(Ink.gold)
                .padding(.horizontal,12*s).frame(height:34*s)
            HStack(spacing:3*s) {
                if unlocked { Image(systemName:"arrow.up.and.down.and.arrow.left.and.right").font(.system(size:9*s)) }
                Text(subtitle).lineLimit(1).minimumScaleFactor(0.72)
                Spacer(minLength:2*s)
                Text("手牌 \(hand)").fixedSize()
            }.font(.system(size:11.5*s,weight:.medium)).foregroundStyle(Ink.dim)
                .padding(.horizontal,12*s).frame(height:17*s)
            Spacer(minLength:0)
            BrassRule().padding(.horizontal,8*s)
        }.frame(width:format.width,height:format.top)
    }
}
