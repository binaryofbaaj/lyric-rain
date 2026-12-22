import Foundation

struct Theme {
    let name: String
    let head: UInt8, trail: [UInt8], lyric: UInt8, glow: UInt8, falling: UInt8, pool: [UInt8], header: UInt8

    static let all = [
        Theme(name: "sakura", head: 225, trail: [218, 175, 132, 96, 89, 53], lyric: 231, glow: 225, falling: 218,
              pool: [218, 175, 132, 96, 89, 53], header: 175),
        Theme(name: "ink", head: 255, trail: [250, 246, 243, 240, 238, 236], lyric: 231, glow: 255, falling: 250,
              pool: [252, 248, 244, 240, 238, 236], header: 245),
        Theme(name: "tide", head: 195, trail: [153, 110, 67, 60, 24, 17], lyric: 231, glow: 159, falling: 153,
              pool: [159, 116, 73, 66, 24, 17], header: 109),
        Theme(name: "matrix", head: 194, trail: [120, 77, 34, 28, 22, 22], lyric: 231, glow: 157, falling: 120,
              pool: [157, 114, 71, 65, 28, 22], header: 71),
    ]
}

private let rainGlyphs: [Unicode.Scalar] = Array("ｦｧｨｩｪｫｬｭｮｯｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789:.=*+-<>¦".unicodeScalars)

private struct Letter { var glyph: Unicode.Scalar, x: Int, y: Int, startY: Double, start: Double, land: Double }
private struct Faller { var glyph: Unicode.Scalar, x: Int, y: Double, vy: Double, wait: Double }
private struct Pooled { var glyph: Unicode.Scalar, x: Int, y: Int, at: Double }

final class RainView {
    private var columns: [(y: Double, speed: Double, length: Int)] = []
    private var width = 0
    private var lineIndex = -1, lineKey = ""
    private var letters: [Letter] = []
    private var fallers: [Faller] = []
    private var pool: [Pooled] = []
    private var lastSongTime = 0.0, lastWall = 0.0

    func reset() { lineIndex = -1; letters.removeAll(); fallers.removeAll() }

    // Lay a line out across up to three centred rows.
    private func layout(_ text: String, width w: Int, middle: Int) -> [(Unicode.Scalar, Int, Int)] {
        let maxWidth = max(10, w - 10)
        var rows: [String] = [], row = ""
        for word in text.split(separator: " ") {
            let candidate = row.isEmpty ? String(word) : row + " " + word
            if Canvas.width(candidate) > maxWidth && !row.isEmpty { rows.append(row); row = String(word) } else { row = candidate }
        }
        if !row.isEmpty { rows.append(row) }
        rows = Array(rows.prefix(3))
        var out: [(Unicode.Scalar, Int, Int)] = []
        for (r, text) in rows.enumerated() {
            var x = (w - Canvas.width(text)) / 2
            let y = middle - rows.count / 2 + r
            for s in text.unicodeScalars {
                if s != " " { out.append((s, x, y)) }
                x += Canvas.isWide(s) ? 2 : 1
            }
        }
        return out
    }

    func draw(into c: inout Canvas, theme: Theme, lyrics: Lyrics?, songTime p: Double, wall t: Double, trackKey: String) {
        let w = c.w, h = c.h
        let dt = max(0, min(0.3, t - lastWall)); lastWall = t
        let middle = h / 2 - 1, poolTop = h - 3

        // ------------------------------------------------ the rain behind everything
        if width != w {
            width = w
            columns = (0..<w).map { _ in (Double.random(in: -Double(h)...Double(h)), Double.random(in: 4...14), Int.random(in: 4...16)) }
        }
        for x in 0..<w where x % 2 == 0 {
            columns[x].y += columns[x].speed * dt
            if columns[x].y - Double(columns[x].length) > Double(h) {
                columns[x] = (Double.random(in: -Double(h)...0), Double.random(in: 4...14), Int.random(in: 4...16)) // a pause, then again
            }
            let head = Int(columns[x].y)
            for k in 0..<columns[x].length {
                let y = head - k
                guard y >= 1, y < h - 1 else { continue }
                let quiet = abs(y - middle) <= 2 // keep the words readable
                let glyph = rainGlyphs[Int(hash(x, y, Int(t * 2 + Double(x % 5))) * Double(rainGlyphs.count))]
                let shade = k == 0 ? theme.head : theme.trail[min(theme.trail.count - 1, k * theme.trail.count / columns[x].length)]
                c.put(x, y, glyph, quiet ? theme.trail.last! : shade)
            }
        }

        // ------------------------------------------------ the lyric line
        guard let lyrics, !lyrics.lines.isEmpty else { lastSongTime = p; return }
        if p < lastSongTime - 1.5 || trackKey != lineKey { reset(); lineKey = trackKey } // a seek back or a new song
        lastSongTime = p
        let lead = 0.7
        let index = lyrics.lines.lastIndex { $0.time <= p + lead } ?? -1
        if index != lineIndex {
            // The old line lets go and falls into the pool.
            for l in letters where p >= l.land {
                fallers.append(Faller(glyph: l.glyph, x: l.x, y: Double(l.y), vy: 0, wait: Double.random(in: 0...0.5)))
            }
            letters.removeAll()
            lineIndex = index
            if index >= 0 {
                let line = lyrics.lines[index]
                for (i, cell) in layout(line.text, width: w, middle: middle).enumerated() {
                    let land = line.time + Double(i) * 0.018
                    letters.append(Letter(glyph: cell.0, x: cell.1, y: cell.2, startY: Double.random(in: -Double(h) * 0.6...0),
                                          start: land - Double.random(in: 0.45...0.8), land: land))
                }
            }
        }
        for l in letters where p >= l.start {
            if p < l.land {
                let u = (p - l.start) / (l.land - l.start)
                let y = l.startY + (Double(l.y) - l.startY) * u * u
                c.text(l.x, Int(y), String(l.glyph), theme.falling)
            } else {
                c.text(l.x, l.y, String(l.glyph), p - l.land < 0.25 ? theme.glow : theme.lyric)
            }
        }

        // ------------------------------------------------ letters falling into the pool
        for i in fallers.indices {
            if fallers[i].wait > 0 { fallers[i].wait -= dt; continue }
            fallers[i].vy += 38 * dt
            fallers[i].y += fallers[i].vy * dt
        }
        for f in fallers where f.y >= Double(poolTop) {
            let taken = pool.filter { $0.x == f.x }.count
            pool.append(Pooled(glyph: f.glyph, x: f.x, y: max(poolTop, h - 2 - taken % 2), at: t))
        }
        fallers.removeAll { $0.y >= Double(poolTop) }
        pool.removeAll { t - $0.at > 30 }
        for f in fallers { c.text(f.x, Int(f.y), String(f.glyph), theme.falling) }
        for d in pool {
            let age = (t - d.at) / 30
            c.text(d.x, d.y, String(d.glyph), theme.pool[min(theme.pool.count - 1, Int(age * Double(theme.pool.count)))])
        }
    }
}
