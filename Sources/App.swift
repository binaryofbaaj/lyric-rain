import Foundation

// ---------------------------------------------------------------- terminal

private var quitFlag: sig_atomic_t = 0

private final class Terminal {
    private var saved = termios()
    private var active = false
    func open() {
        guard tcgetattr(STDIN_FILENO, &saved) == 0 else { return }
        var mode = saved
        mode.c_lflag &= ~tcflag_t(ICANON | ECHO)
        tcsetattr(STDIN_FILENO, TCSANOW, &mode)
        active = true
        write("\u{1b}[?1049h\u{1b}[?25l\u{1b}[?7l\u{1b}[2J")
    }
    func close() {
        guard active else { return }
        write("\u{1b}[0m\u{1b}[?7h\u{1b}[?25h\u{1b}[?1049l")
        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
        active = false
    }
    func keys() -> [UInt8] {
        var item = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&item, 1, 0) > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: 32)
        let n = read(STDIN_FILENO, &bytes, bytes.count)
        guard n > 0 else { return [113] }
        let chunk = Array(bytes.prefix(n))
        if chunk == [27] { return [113] }
        return chunk.contains(27) ? [] : chunk
    }
}

private func write(_ s: String) { FileHandle.standardOutput.write(Data(s.utf8)) }

private func terminalSize() -> (Int, Int) {
    var size = winsize()
    _ = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size)
    return (size.ws_col > 0 ? min(240, Int(size.ws_col)) : 100, size.ws_row > 0 ? min(80, Int(size.ws_row)) : 30)
}

// ---------------------------------------------------------------- shared state

enum Found { case looking, missing, lyrics(Lyrics) }

private final class State {
    private let lock = NSLock()
    private var _playback: Playback?
    private var _lyrics: [String: Found] = [:]
    var playback: Playback? { get { lock.lock(); defer { lock.unlock() }; return _playback } set { lock.lock(); _playback = newValue; lock.unlock() } }
    func lyrics(_ key: String) -> Found? { lock.lock(); defer { lock.unlock() }; return _lyrics[key] }
    func setLyrics(_ key: String, _ f: Found) { lock.lock(); _lyrics[key] = f; lock.unlock() }
}

private func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(max(0, s)) / 60, Int(max(0, s)) % 60) }

private func frame(_ w: Int, _ h: Int, view: RainView, theme: Theme, track: Track?, lyrics: Found?, position: Double,
                   playing: Bool, wall: Double, offset: Double, color: Bool, hints: Bool) -> String {
    var c = Canvas(w, h)
    var found: Lyrics?
    if case .lyrics(let l)? = lyrics { found = l }
    view.draw(into: &c, theme: theme, lyrics: found, songTime: position + offset, wall: wall, trackKey: track?.key ?? "")
    if let track {
        let title = "♪ " + track.title + "  ·  " + track.artist + (playing ? "" : "   (paused)")
        c.text(2, 0, String(title.prefix(max(10, w - 20))), theme.header)
        let time = clock(position) + " / " + clock(track.duration)
        c.text(w - time.count - 2, 0, time, theme.trail[2])
        let barW = w - 4, filled = track.duration > 0 ? Int(Double(barW) * min(1, position / track.duration)) : 0
        for x in 0..<barW { c.put(2 + x, h - 1, x < filled ? "━" : "─", x < filled ? theme.trail[1] : theme.trail.last!) }
        var note: String?
        if lyrics == nil { note = "" }
        else if case .looking? = lyrics { note = "looking for lyrics…" }
        else if found == nil { note = "no lyrics found for this one, just rain" }
        else if found?.instrumental == true { note = "instrumental" }
        else if found?.synced == false { note = "(lyrics without timing, paced evenly)" }
        if let note { c.text((w - Canvas.width(note)) / 2, h - 3, note, theme.trail[3]) }
    } else {
        let note = "play something in Spotify or Apple Music"
        c.text((w - Canvas.width(note)) / 2, h / 2 - 1, note, theme.header)
    }
    if hints {
        let hint = "t theme  ·  [ ] sync  ·  q quit" + (offset != 0 ? String(format: "   (%+.2fs)", offset) : "")
        c.text(2, h - 2, hint, theme.trail.last!)
    }
    return c.render(color: color)
}

// ---------------------------------------------------------------- main

@main struct LyricRain {
    static let usage = """
    lyric-rain: the song you're playing, its lyrics falling like rain.

      lyric-rain               Follow Spotify or Apple Music (t theme, [ and ] nudge the timing, q quit)
      lyric-rain --demo        Play a little built-in song instead
      lyric-rain --theme ink   sakura, ink, tide or matrix
      lyric-rain --frame 30    Print one frame of the demo at 30 seconds and exit
      lyric-rain --find "Artist - Title"   Check whether a song has lyrics

    Lyrics come from LRCLIB (lrclib.net). macOS asks once to let your terminal talk to Spotify or Music.
    """

    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--help") || args.contains("-h") { print(usage); return }
        var themeIndex = 0
        if let i = args.firstIndex(of: "--theme") {
            guard i + 1 < args.count, let t = Theme.all.firstIndex(where: { $0.name == args[i + 1].lowercased() }) else {
                fail("Use --theme " + Theme.all.map(\.name).joined(separator: "|"))
            }
            themeIndex = t; args.removeSubrange(i...i + 1)
        }
        let color = ProcessInfo.processInfo.environment["NO_COLOR"] == nil
        let tty = isatty(STDOUT_FILENO) == 1

        if args.count == 2, args[0] == "--frame", let at = Double(args[1]) {
            let env = ProcessInfo.processInfo.environment
            var (w, h) = tty ? terminalSize() : (100, 30)
            if let c = env["COLUMNS"].flatMap(Int.init), let l = env["LINES"].flatMap(Int.init) { (w, h) = (c, l) }
            let view = RainView()
            var text = ""
            for step in 0...48 { // let the rain and the letters settle
                let p = at - 4 + Double(step) / 12
                text = frame(w, h - 1, view: view, theme: Theme.all[themeIndex], track: Demo.track, lyrics: .lyrics(Demo.lyrics),
                             position: p, playing: true, wall: Double(step) / 12, offset: 0,
                             color: color && (tty || env["FORCE_COLOR"] != nil), hints: false)
            }
            print(text)
            return
        }
        if args.count == 2, args[0] == "--find" { // "Artist - Title": check that a song has lyrics
            let parts = args[1].components(separatedBy: " - ")
            guard parts.count == 2 else { fail("Use --find \"Artist - Title\"") }
            let track = Track(title: parts[1], artist: parts[0], album: "", duration: 0)
            guard let l = LyricsSource.find(track) else { print("No lyrics found."); return }
            print(l.instrumental ? "Instrumental." : "\(l.lines.count) lines, \(l.synced ? "time-synced" : "not synced")")
            if let first = l.lines.first(where: { !$0.text.isEmpty }) { print(String(format: "first line at %.1fs", first.time)) }
            return
        }
        let demo = args == ["--demo"]
        guard demo || args.isEmpty else { fail(usage) }
        guard tty && isatty(STDIN_FILENO) == 1 else { fail("Run lyric-rain in a terminal, or use --frame 30 for a still.") }

        let state = State()
        if !demo {
            Thread { // ask the music app what's playing, every second
                while quitFlag == 0 {
                    let p = NowPlaying.poll()
                    state.playback = p
                    if let track = p?.track, state.lyrics(track.key) == nil {
                        state.setLyrics(track.key, .looking)
                        Thread { state.setLyrics(track.key, LyricsSource.find(track).map(Found.lyrics) ?? .missing) }.start()
                    }
                    sleep(1)
                }
            }.start()
        }

        signal(SIGINT) { _ in quitFlag = 1 }
        signal(SIGTERM) { _ in quitFlag = 1 }
        signal(SIGHUP) { _ in quitFlag = 1 }
        let terminal = Terminal()
        terminal.open()
        defer { terminal.close() }
        let view = RainView()
        let start = ProcessInfo.processInfo.systemUptime
        var size = (0, 0), offset = 0.0
        while quitFlag == 0 {
            for key in terminal.keys() {
                switch key {
                case 113, 81, 3: quitFlag = 1
                case 116, 84: themeIndex = (themeIndex + 1) % Theme.all.count
                case 91: offset -= 0.25
                case 93: offset += 0.25
                default: break
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            var track: Track?, lyrics: Found?, position = 0.0, playing = false
            if demo {
                track = Demo.track; lyrics = .lyrics(Demo.lyrics); playing = true
                position = (now - start).truncatingRemainder(dividingBy: Demo.track.duration)
            } else if let p = state.playback {
                track = p.track; playing = p.playing
                position = p.position + (p.playing ? now - p.at : 0)
                lyrics = state.lyrics(p.track.key)
            }
            let s = terminalSize()
            let clear = s != size ? "\u{1b}[2J" : ""
            size = s
            write(clear + "\u{1b}[H" + frame(s.0, s.1, view: view, theme: Theme.all[themeIndex], track: track, lyrics: lyrics,
                                             position: position, playing: playing, wall: now - start, offset: offset, color: color, hints: true))
            usleep(50_000)
        }
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("lyric-rain: \(message)\n".utf8))
        exit(1)
    }
}
