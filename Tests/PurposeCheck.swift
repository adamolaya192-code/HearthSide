import CoreGraphics
import Foundation

@main enum PurposeCheck {
    static func verify(_ condition: @autoclosure () -> Bool, _ what: @autoclosure () -> String) {
        guard !condition() else { return }
        print("FAIL", what())
        exit(1)
    }

    static func main() throws {
        setbuf(stdout, nil)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        let catalog = try Catalog(url: root.appendingPathComponent("cards.tsv"))
        let details = CardDetails(url: root.appendingPathComponent("details.json"))
        CardDetails.shared = details
        let related = Related(catalog: catalog, details: details)
        let pool = related.pool
        func card(_ name: String) -> Card { pool.first { $0.name == name }! }
        func uses(_ name: String, summoned: Bool = false) -> Set<Purpose> { Purpose.of(card(name), details.lookup(card(name))!, summoned: summoned) }

        // Read by hand. The second half holds wordings that were wrong at some point.
        let sample: [(String, Set<Purpose>)] = [
            ("背刺", [.single]), ("妖术", [.single]), ("斩杀", [.single]), ("伊特努丝", [.single]), ("寒冰箭", [.single, .disrupt]),
            ("奥术射击", [.single, .reach]), ("闪电风暴", [.sweep]), ("地狱烈焰", [.sweep, .reach]), ("刀扇", [.sweep, .cards]),
            ("噬灵疫病", [.sweep, .heal]), ("吸血蚊", [.reach, .heal]), ("克罗妮卡", [.reach]), ("混乱打击", [.reach, .cards]),
            ("吵吵机器人", [.taunt]), ("女巫的学徒", [.taunt, .cards]), ("孵化辅助师", [.taunt, .buff]), ("希亚玛特", [.taunt, .rush]),
            ("末日守卫", [.rush]), ("喉魔异教徒", [.disrupt]), ("法术反制", [.disrupt]), ("卑劣的脏鼠", [.taunt, .disrupt]),
            ("小动物看护者", [.heal]), ("捕鼠陷阱", [.summon]), ("暗誓信徒", [.summon, .heal]), ("团队领袖", [.buff]), ("大领主弗塔根", [.buff]),
            ("坑道地卜师", [.buff]), ("现场播报员", [.weapon]), ("私运的铁铲", [.weapon, .cards]), ("炽焰祈咒", [.cards]),
            ("激活", [.mana]), ("玉莲帮荷官", [.cards, .mana]), ("伺机待发", [.mana]), ("暮光幼龙", [.other]), ("好奇的探险者", [.other]),
            ("升腾", [.summon]), ("腐心支配者", [.other]), ("绝境贿赂", [.summon]), ("虹吸生长", [.heal]), ("飞火流星·芬杰", [.summon]),
            ("安瑟祭司", [.taunt]), ("鱼人招潮者", [.other]), ("冰冻陷阱", [.single]), ("引雷针", [.single]), ("陷害", [.sweep, .cards]),
            ("涣漫洪流", [.sweep]), ("克罗格，环形山之王", [.sweep]), ("卡多雷女祭司", [.disrupt]), ("石头穴居人", [.single, .taunt]),
            ("审讯", [.summon]), ("跟随证据", [.summon]), ("宝库闯入者", [.mana]), ("平行现实", [.mana]), ("雷兹迪尔", [.disrupt]),
            ("多彩龙巢母", [.rush, .mana]), ("命令之爪", [.weapon, .buff]), ("觅食的狐龙", [.taunt, .cards]), ("恶魔监禁", [.disrupt, .buff]),
            ("怒袭甲龙", [.single]), ("主厨奈瑟雷克", [.mana]), ("耐普图隆，潮汐之王", [.buff])
        ]
        for (name, wanted) in sample {
            verify(uses(name) == wanted, "\(name): \(uses(name).map(\.name)), not \(wanted.map(\.name))")
        }
        // On the board without being played: no Battlecry, but the Deathrattle stays.
        verify(uses("时空构造体") == [.single, .cards] && uses("时空构造体", summoned: true) == [.other], "summoned without Battlecry")
        verify(uses("托维尔先锋", summoned: true) == [.taunt, .heal], "a Deathrattle still counts")
        var count: [Purpose: Int] = [:]
        for card in pool { for use in Purpose.of(card, details.lookup(card)!) { count[use, default: 0] += 1 } }
        verify(Purpose.allCases.allSatisfy { count[$0, default: 0] > 40 } && count[.other]! < 145, "every use has cards: \(count)")
        verify(Set(Purpose.families.flatMap { $0 }) == Set(Purpose.allCases) && Purpose.families.flatMap { $0 }.count == Purpose.allCases.count, "each use is listed once")

        // The formulas against counting every possible offer.
        func three(_ wanted: Int, of n: Int) -> Double {
            var hits = 0, all = 0
            for a in 0..<n { for b in (a+1)..<max(n, a+1) { for c in (b+1)..<max(n, b+1) { all += 1; if a < wanted || b < wanted || c < wanted { hits += 1 } } } }
            return Double(hits) / Double(all)
        }
        for (k, n) in [(0, 13), (1, 13), (5, 13), (12, 13), (16, 40), (3, 3), (39, 40)] {
            verify(abs(RelatedGroup.atLeastOne(k, of: n) - three(k, of: n)) < 1e-9, "\(k) of \(n)")
        }
        func byType(_ parts: [Double]) -> Double {
            var sum = 0.0, all = 0.0
            for a in 0..<parts.count { for b in (a+1)..<max(parts.count, a+1) { for c in (b+1)..<max(parts.count, b+1) {
                all += 1; sum += 1 - (1-parts[a])*(1-parts[b])*(1-parts[c])
            } } }
            return sum / all
        }
        for parts in [[0.1, 0.5, 0.2, 0.9], [0, 0, 0, 1], [0.3, 0.3, 0.3], [0.25, 0, 0.75, 0.5, 1, 0.1, 0.2]] as [[Double]] {
            verify(abs(RelatedGroup.atLeastOne(parts) - byType(parts)) < 1e-9, "types \(parts)")
        }
        verify(abs(RelatedGroup.atLeastOne([0.5, 0.5]) - 0.75) < 1e-9 && RelatedGroup.atLeastOne(2, of: 2) == 1, "fewer than three to choose from")

        // The list that started all this.
        let burn = related.groups(for: card("炽焰祈咒"), in: RelatedContext(heroClass: "SHAMAN"))[0], shares = burn.shares(details).flatMap { $0 }
        verify(burn.isLong && burn.offersThree && !burn.summoned && burn.cards.count == 156, "炽焰祈咒 offers three of 156")
        print("炽焰祈咒", shares.map { "\($0.purpose.name) \($0.cards.count) \($0.percent)" }.joined(separator: "  "))
        verify(shares.map(\.purpose) == Purpose.families.flatMap { $0 }.filter { p in shares.contains { $0.purpose == p } } &&
               Set(shares.flatMap(\.cards)) == Set(burn.cards), "every card has a use")
        for share in shares {
            let part = burn.part(share)
            verify(part.cards == share.cards && part.sections.allSatisfy { !$0.cards.isEmpty } && share.chance > 0 && share.chance <= 1, share.purpose.name)
        }
        let map = related.groups(for: card("登山地图"), in: RelatedContext(heroClass: "SHAMAN"))[0]
        verify(map.way == .types && map.isLong && map.shares(details).flatMap { $0 }.allSatisfy { $0.chance <= 1 }, "登山地图 offers three types")
        var long = 0, ways: [String: Int] = [:]
        // Reading the texts takes most of the time, and doesn't depend on the other classes.
        var found = [[(Card, RelatedGroup)]](repeating: [], count: HeroClass.all.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: found.count) { i in
            let context = RelatedContext(heroClass: HeroClass.all[i].id)
            let groups = pool.flatMap { card in related.groups(for: card, in: context).filter(\.isLong).map { (card, $0) } }
            lock.withLock { found[i] = groups }
        }
        for (card, group) in found.joined() {
            long += 1
            ways["\(group.way)" + (group.summoned ? " summoned" : ""), default: 0] += 1
            let all = group.shares(details).flatMap { $0 }
            verify(!all.isEmpty && all.allSatisfy { $0.chance > 0 && $0.chance <= 1.000001 } && (group.title.contains("召唤") ? group.summoned : true), "\(card.name) \(group.title)")
        }
        print("Long lists", long, ways.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })

        checkPlaces(pool)
        print("OK purposes of", pool.count, "cards,", sample.count, "read by hand;", Purpose.allCases.map { "\($0.name) \(count[$0]!)" }.joined(separator: "  "))
    }

    /// Sidebars at both edges and the columns of the main window, on several screens and in every size that the player can choose.
    static func checkPlaces(_ pool: [Card]) {
        var tested = 0, beyondCount = 0, columns: [String: Int] = [:]
        // One card of every shape. They differ in height, but nothing next to them may move.
        let shapes = Dictionary(grouping: pool) { "\($0.type) \(FaceShape.visible($0))" }.sorted { $0.key < $1.key }.map { $0.value[0] }
        verify(shapes.count >= 7 && Set(shapes.map { FaceShape.size(240, $0).width }).count == 1 && shapes.allSatisfy {
            let slot = FaceShape.slot($0), size = FaceShape.size(240, $0)
            return CGRect(origin: .zero, size: FaceShape.image).contains(slot) && size.height <= ceil(240*FaceShape.ratio)+5 && abs(size.width/size.height-slot.width/slot.height) < 0.01
        }, "single cards: \(shapes.map(\.name))")
        // In a match at this size, the pictures of the latest plays begin 191 points from the left edge.
        let measured = CGRect(x: 0, y: 0, width: 1710, height: 1073)
        for zoom in [0.8, 1, 1.2, 1.5] as [CGFloat] {
            let mine = TableLayout.live(in: measured, zoom: zoom, mine: true), theirs = TableLayout.live(in: measured, zoom: zoom, mine: false)
            let usual = PanelFormat(mine, in: measured, preview: false), snug = PanelFormat(theirs, in: measured, preview: false, usual: mine.width)
            verify(theirs.maxX <= 189 && theirs.width >= min(mine.width, 175), "the left sidebar ends before the latest plays at \(zoom): \(theirs)")
            verify(theirs.maxY == mine.maxY && (zoom > 1.2 || snug.scale == usual.scale), "its type is no smaller at \(zoom): \(snug.scale) \(usual.scale)")
            verify(TableLayout(in: measured, zoom: zoom).left.width == theirs.width, "the preview is as wide as in a match at \(zoom)")
        }
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        verify(TableLayout.live(in: wide, zoom: 1.2, mine: false).width == TableLayout.live(in: wide, zoom: 1.2, mine: true).width, "nothing changes where there is room")
        for (width, height) in [(1024, 768), (1280, 800), (1440, 900), (1710, 1073), (1920, 1080), (2560, 1440), (3440, 1440)] as [(CGFloat, CGFloat)] {
            for zoom in [0.8, 1, 1.2, 1.5] as [CGFloat] {
                let area = CGRect(x: 40, y: 20, width: width, height: height), name = "\(width)×\(height) at \(zoom)"
                let mine = TableLayout.live(in: area, zoom: zoom, mine: true), theirs = TableLayout.live(in: area, zoom: zoom, mine: false)
                let full = FaceShape.width(in: area)
                // The main window in the middle of the screen: two columns, or a single one if it is narrow.
                let window = min(1044, width-40), left = CGRect(x: area.midX-0.256*window, y: area.midY-280, width: 0.35*window, height: 500)
                let right = left.offsetBy(dx: 0.381*window, dy: 0), single = CGRect(x: area.midX-170, y: area.midY-280, width: 340, height: 500)
                for (source, other, prefersRight) in [(mine, theirs, false), (theirs, mine, true), (left, nil, true), (right, nil, false), (single, nil, true)] as [(CGRect, CGRect?, Bool)] {
                    let inGame = other != nil, scale = inGame ? min(1.35, max(0.92, mine.width/230*1.1)) : 1
                    let overview = CGSize(width: 222*scale, height: min(400*scale, floor(height*0.82)))
                    let card = FaceShape.size(full, shapes.max { FaceShape.visible($0).height < FaceShape.visible($1).height }!)
                    let place = HoverPlace(source: source, area: area, other: other, card: card, inGame: inGame, prefersRight: prefersRight)
                    if inGame { verify(place.toRight == prefersRight, "a sidebar opens towards the middle, \(name)") }
                    // Beside the column if the screen has room for a card and its list there.
                    let fits = (place.toRight ? area.maxX-source.maxX : source.minX-area.minX) >= card.width+overview.width+17
                    verify(fits || width < 1440 && !inGame, "room beside the column, \(name)")
                    for i in 0..<20 {
                        let row = CGRect(x: source.minX+8, y: source.maxY-28*zoom*CGFloat(i+2), width: source.width-16, height: 27*zoom)
                        guard row.minY > source.minY else { break }
                        tested += 1
                        let shape = shapes[i % shapes.count], card = FaceShape.size(full, shape)
                        let place = HoverPlace(source: source, area: area, other: other, card: card, inGame: inGame, prefersRight: prefersRight)
                        let at = "\(name) row \(i) \(place.toRight ? "to the right" : "to the left")"
                        let list = place.list(overview, row: row), face = place.face(card, row: row, list: list)
                        // Seen from the row, the card comes first, its explanation right behind it, and nothing in between.
                        verify(abs(place.toRight ? list.minX-face.maxX-6 : face.minX-list.maxX-6) < 0.01 && face.minY < list.maxY && list.minY < face.maxY,
                               "the card stands before its list, \(at)")
                        verify(area.contains(list) && area.contains(face), "both are on the screen, \(at)")
                        // Right beside its row and in one block with the list, wherever that is on the screen.
                        verify(face.minY <= row.minY+0.01 && face.maxY >= row.maxY-0.01, "the whole row is beside its card, \(at)")
                        verify(abs(face.maxY-list.maxY) < 0.01 || abs(face.minY-list.minY) < 0.01 && abs(list.minY-area.minY-5) < 0.01, "one block, \(at)")
                        // In the middle of the row, unless the screen ends there.
                        verify(abs(face.midY-row.midY) < 0.01 || abs(face.maxY-area.maxY+5) < 0.01 || abs(list.minY-area.minY-5) < 0.01 || abs(face.minY-area.minY-5) < 0.01,
                               "level with the row, \(at)")
                        do { // the other side of the screen shows the same, mirrored
                            func mirror(_ r: CGRect) -> CGRect { CGRect(x: 2*area.midX-r.maxX, y: r.minY, width: r.width, height: r.height) }
                            let twin = HoverPlace(source: mirror(source), area: area, other: other.map(mirror), card: card, inGame: inGame, prefersRight: !prefersRight)
                            func same(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX-b.minX) < 0.01 && abs(a.minY-b.minY) < 0.01 && a.size == b.size }
                            let field = place.field(beside: list, wanted: 500), other = twin.field(beside: mirror(list), wanted: 500), grid = CGSize(width: 300, height: 400)
                            verify(twin.toRight != place.toRight && same(twin.list(overview, row: mirror(row)), mirror(list)) && same(twin.face(card, row: mirror(row), list: mirror(list)), mirror(face)) &&
                                   abs(field.width-other.width) < 0.01 && field.beyond == other.beyond &&
                                   same(twin.faces(grid, beside: mirror(list), line: mirror(row), beyond: field.beyond), mirror(place.faces(grid, beside: list, line: row, beyond: field.beyond))),
                                   "both sides read alike, \(at)")
                        }
                        if fits {
                            verify(abs(place.toRight ? face.minX-source.maxX-6 : source.minX-face.maxX-6) < 0.01, "they touch the column, \(at)")
                            verify(!list.intersects(source) && !face.intersects(source), "the column stays visible, \(at)")
                        } else { verify(!list.intersects(row) || !face.intersects(row), "some of the row stays visible, \(at)") }
                        if let other, width >= 1280 { verify(!list.intersects(other) && !face.intersects(other), "the other sidebar stays visible, \(at)") }
                        let alone = place.face(card, row: row, list: nil)
                        verify(area.contains(alone) && (!fits || !alone.intersects(source)), "a card without a list, \(at)")
                        let field = place.field(beside: list, wanted: FaceLayout.width(columns: 3, scale: scale))
                        if i == 0, field.beyond { beyondCount += 1 }
                        for n in [1, 2, 3, 5, 8, 9, 31] {
                            let grid = FaceLayout(title: "", cards: Array(pool.prefix(n)), room: CGSize(width: field.width, height: height-12), full: full, scale: scale)
                            if i == 0 {
                                checkGrid(grid, Array(pool.prefix(n)), "\(n) cards, \(name)")
                                if n == 31 { columns["\(grid.pages[0].count)", default: 0] += 1 }
                            }
                            for line in [0, 6, 12] {
                                let rect = CGRect(x: list.minX+10, y: list.maxY-min(overview.height-10, (80+23*CGFloat(line))*scale), width: 200*scale, height: 23*scale)
                                let faces = place.faces(grid.size, beside: list, line: rect, beyond: field.beyond)
                                verify(area.contains(faces) && abs(field.beyond == place.toRight ? faces.minX-list.maxX-6 : list.minX-faces.maxX-6) < 0.01,
                                       "the cards for a use stand right next to the overview, \(at): \(faces)")
                                verify(faces.minY <= rect.midY && faces.maxY >= rect.midY, "and at the height of its line, \(at)")
                                if let other, width >= 1440 || width >= 1280 && zoom <= 1 { verify(!faces.intersects(other), "the cards stay clear of the other sidebar, \(at)") }
                            }
                        }
                    }
                }
            }
        }
        print("Places", tested, "rows,", beyondCount, "grids beyond the overview; first pages",
              columns.sorted { $0.key < $1.key }.map { "\($0.key) cards \($0.value)" })
        let goal = CGRect(x: 100, y: 100, width: 200, height: 300)
        func heads(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) -> Bool { HoverPlace.heads(from: CGPoint(x: a.0, y: a.1), to: CGPoint(x: b.0, y: b.1), for: goal) }
        verify(heads((400, 250), (380, 250)) && heads((400, 450), (380, 430)) && heads((40, 90), (60, 110)), "straight or slanting towards the list")
        verify(!heads((400, 250), (400, 220)) && !heads((400, 250), (398, 200)) && !heads((380, 250), (400, 250)) && !heads((200, 200), (190, 200)), "down the rows, away, or inside")
    }

    static func checkGrid(_ grid: FaceLayout, _ cards: [Card], _ name: String) {
        let bounds = CGRect(origin: .zero, size: grid.size), first = grid.pages[0].count
        verify(grid.pages.flatMap { $0 } == cards && grid.pages.dropLast().allSatisfy { $0.count == first } && first <= 9, "every card once, \(name)")
        for i in 0..<first {
            let rect = grid.rect(i), large = grid.enlarged(i)
            verify(bounds.contains(rect) && rect.minY >= grid.head && (0..<i).allSatisfy { !grid.rect($0).intersects(rect) }, "cards apart from each other, \(name)")
            verify(bounds.contains(large) && large.insetBy(dx: -0.01, dy: -0.01).contains(rect) || !grid.enlarges, "a card grows inside the panel, \(name)")
            verify(grid.hit(CGPoint(x: rect.midX, y: rect.midY), page: 0) == i, "the card under the pointer, \(name)")
        }
        // Readable: as printed on the 150 points of a small column at least, unless the place itself is narrower.
        verify(grid.width >= 150 || grid.size.width > 0 && first <= 3, "readable cards, \(name): \(grid.width)")
    }
}
