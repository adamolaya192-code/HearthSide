import CoreGraphics

/// Registration from the deck-list thumbnail to its full-resolution painting.
/// x and y are top-left-origin pixels in the painting; scale is art pixels
/// per thumbnail pixel. A mismatched or missing painting leaves the tile intact.
struct ArtFocus {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat

    private static func rgb(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            let format = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let context = CGContext(data: ptr.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: format) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? bytes : nil
    }

    private struct Probe {
        let x: CGFloat, y: CGFloat
        let r: Int, g: Int, b: Int
    }

    static func locate(tile: CGImage, art: CGImage) -> ArtFocus? {
        guard tile.width == 256, tile.height == 59, art.width == 512, art.height == 512,
              let small = rgb(tile, width: 256, height: 59),
              let large = rgb(art, width: 256, height: 256) else { return nil }

        // The outer edges can have white padding or parts of another tile.
        // Sample only the interior of the focus area. Interleave light and
        // dark regions by starting each row near the middle.
        var probes: [Probe] = []
        for y in [22, 36, 8, 50] {
            for x in [166, 124, 208, 152, 194, 110, 180, 138, 222] {
                let i = (y * 256 + x) * 4
                let r = Int(small[i]), g = Int(small[i+1]), b = Int(small[i+2])
                if min(r,g,b) < 245 {
                    probes.append(Probe(x: CGFloat(x) + 0.5 - 168, y: CGFloat(y) - 29,
                                        r: r, g: g, b: b))
                }
            }
        }
        guard probes.count >= 24 else { return nil }

        // Search half-size art. Precompute all offsets once per scale, then
        // discard a candidate as soon as it cannot improve the best score.
        var best = probes.count * 3 * 56
        var hit: ArtFocus?
        func search(scales: StrideThrough<Int>, xs: ClosedRange<Int>, ys: ClosedRange<Int>, step: Int) {
            for percent in scales {
                let factor = CGFloat(percent) / 200
                let dx = probes.map { Int(($0.x * factor).rounded()) }
                let dy = probes.map { Int(($0.y * factor).rounded()) }
                let offsets = probes.indices.map { (dx[$0] + dy[$0] * 256) * 4 }
                let x0 = max(xs.lowerBound, -dx.min()!), x1 = min(xs.upperBound, 255 - dx.max()!)
                let y0 = max(ys.lowerBound, -dy.min()!), y1 = min(ys.upperBound, 255 - dy.max()!)
                for y in stride(from: y0, through: y1, by: step) {
                    for x in stride(from: x0, through: x1, by: step) {
                        var error = 0
                        let start = (y * 256 + x) * 4
                        for j in probes.indices {
                            let i = start + offsets[j]
                            let p = probes[j]
                            error += abs(Int(large[i])-p.r) + abs(Int(large[i+1])-p.g) + abs(Int(large[i+2])-p.b)
                            if error >= best { break }
                        }
                        if error < best {
                            best = error
                            hit = ArtFocus(x: CGFloat(2*x+1), y: CGFloat(2*y+1), scale: factor*2)
                        }
                    }
                }
            }
        }
        search(scales: stride(from: 60, through: 440, by: 14), xs: 0...255, ys: 0...255, step: 3)
        guard let initial = hit else { return nil }
        let x = Int(initial.x/2), y = Int(initial.y/2), s = Int((initial.scale * 100).rounded())
        search(scales: stride(from: s-18, through: s+18, by: 2),
               xs: (x-5)...(x+5), ys: (y-5)...(y+5), step: 1)
        return best < probes.count * 3 * 25 ? hit : nil
    }
}
