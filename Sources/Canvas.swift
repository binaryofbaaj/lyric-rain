import Foundation

// ---------------------------------------------------------------- noise

@inline(__always) func hash(_ x: Int, _ y: Int, _ s: Int = 0) -> Double {
    var h = UInt64(bitPattern: Int64(x &* 374761393 &+ y &* 668265263 &+ s &* 2147483647))
    h = (h ^ (h >> 13)) &* 1274126177
    h ^= h >> 16
    return Double(h & 0xFFFF) / 65535
}

func noise(_ x: Double, _ y: Double, _ s: Int = 0) -> Double {
    let xi = Int(floor(x)), yi = Int(floor(y))
    let fx = x - floor(x), fy = y - floor(y)
    let u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy)
    let a = hash(xi, yi, s), b = hash(xi + 1, yi, s), c = hash(xi, yi + 1, s), d = hash(xi + 1, yi + 1, s)
    return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
}

func fbm(_ x: Double, _ y: Double, _ s: Int = 0, octaves: Int = 4) -> Double {
    var sum = 0.0, amp = 0.5, f = 1.0
    for o in 0..<octaves { sum += amp * noise(x * f, y * f, s + o * 17); amp *= 0.5; f *= 2.07 }
    return sum
}

@inline(__always) func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

// ---------------------------------------------------------------- canvas

struct Canvas {
    let w: Int, h: Int
    var glyph: [Unicode.Scalar], color: [UInt8], wide: [Bool]

    init(_ w: Int, _ h: Int) {
        self.w = w; self.h = h
        glyph = Array(repeating: " ", count: w * h)
        color = Array(repeating: 250, count: w * h)
        wide = Array(repeating: false, count: w * h)
    }

    mutating func put(_ x: Int, _ y: Int, _ g: Unicode.Scalar, _ c: UInt8) {
        guard x >= 0, y >= 0, x < w, y < h else { return }
        glyph[y * w + x] = g; color[y * w + x] = c
    }

    static func isWide(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v) || (0xFF00...0xFF60).contains(v)
    }

    static func width(_ s: String) -> Int { s.unicodeScalars.reduce(0) { $0 + (isWide($1) ? 2 : 1) } }

    // Writes text; wide characters (kanji) take two cells.
    mutating func text(_ x: Int, _ y: Int, _ s: String, _ c: UInt8) {
        var cx = x
        for scalar in s.unicodeScalars {
            let two = Canvas.isWide(scalar)
            if two && cx + 1 >= w { break }
            put(cx, y, scalar, c)
            if two, cx + 1 >= 0, cx + 1 < w, y >= 0, y < h { wide[y * w + cx + 1] = true; glyph[y * w + cx + 1] = " " }
            cx += two ? 2 : 1
        }
    }

    func render(color useColor: Bool) -> String {
        var out = ""
        out.reserveCapacity(w * h * 4)
        var last: UInt8 = 0
        for y in 0..<h {
            if y > 0 { out += "\r\n" }
            for x in 0..<w {
                let i = y * w + x
                if wide[i] { continue }
                if useColor && glyph[i] != " " && color[i] != last {
                    out += "\u{1b}[38;5;\(color[i])m"; last = color[i]
                }
                out.unicodeScalars.append(glyph[i])
            }
        }
        if useColor { out += "\u{1b}[0m" }
        return out
    }
}
