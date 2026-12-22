#if canImport(AppKit)
import AppKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Track: Equatable {
    var title: String, artist: String, album: String, duration: Double
    var key: String { "\(artist)\u{1}\(title)" }
}

struct Playback { var track: Track, position: Double, playing: Bool, at: Double }

#if os(macOS)
// Asks Spotify or Apple Music (only if one is running) what's playing. macOS asks once for permission.
enum NowPlaying {
    private static let apps = [("com.spotify.client", "Spotify", 1000.0), ("com.apple.Music", "Music", 1.0)]

    static func poll() -> Playback? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var paused: Playback?
        for (bundle, name, durationScale) in apps where running.contains(bundle) {
            let script = """
            tell application "\(name)"
                if player state is stopped then return ""
                set t to current track
                return (player state as text) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & ((duration of t) as text) & tab & (player position as text)
            end tell
            """
            guard let out = run(script) else { continue }
            let f = out.components(separatedBy: "\t")
            guard f.count == 6 else { continue }
            func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
            let p = Playback(track: Track(title: f[1], artist: f[2], album: f[3], duration: number(f[4]) / durationScale),
                             position: number(f[5]), playing: f[0].hasPrefix("playing"), at: ProcessInfo.processInfo.systemUptime)
            if p.playing { return p }
            paused = paused ?? p
        }
        return paused
    }

    private static func run(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        return text.isEmpty ? nil : text
    }
}
#else
// Asks Windows what's playing (see WindowsMedia.swift).
enum NowPlaying {
    static func poll() -> Playback? {
        guard let n = WindowsMedia.now() else { return nil }
        return Playback(track: Track(title: n.title, artist: n.artist, album: n.album, duration: n.duration),
                        position: n.position, playing: n.playing, at: n.at)
    }
}
#endif

struct Line { var time: Double, text: String }

struct Lyrics {
    var lines: [Line]
    var synced: Bool
    var instrumental = false

    // "[01:23.45] words" lines.
    static func parseLRC(_ text: String) -> [Line] {
        var out: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw), stamps: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1].replacingOccurrences(of: ",", with: ".")) {
                    stamps.append(m * 60 + s)
                }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for t in stamps { out.append(Line(time: t, text: words)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    // Plain lyrics get spread evenly across the song.
    static func paced(_ text: String, duration: Double) -> [Line] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }
        let start = 12.0, span = max(30, duration - 20)
        return lines.enumerated().map { Line(time: start + span * Double($0.offset) / Double(lines.count), text: $0.element) }
    }
}

// Lyrics from LRCLIB (lrclib.net): free and open, no account. Only the song's title, artist, album and length are sent.
enum LyricsSource {
    private static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("lyric-rain")

    private static func get(_ url: URL) -> Any? {
        var result: Any?
        let done = DispatchSemaphore(value: 0)
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("lyric-rain", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200, let data { result = try? JSONSerialization.jsonObject(with: data) }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    private static func lyrics(from json: [String: Any], duration: Double) -> Lyrics? {
        if json["instrumental"] as? Bool == true { return Lyrics(lines: [], synced: true, instrumental: true) }
        if let lrc = json["syncedLyrics"] as? String, !lrc.isEmpty {
            let lines = Lyrics.parseLRC(lrc)
            if !lines.isEmpty { return Lyrics(lines: lines, synced: true) }
        }
        if let plain = json["plainLyrics"] as? String, !plain.isEmpty {
            return Lyrics(lines: Lyrics.paced(plain, duration: duration), synced: false)
        }
        return nil
    }

    static func find(_ track: Track) -> Lyrics? {
        var fnv: UInt64 = 0xcbf29ce484222325                          // a stable name for the cache file
        for byte in track.key.utf8 { fnv = (fnv ^ UInt64(byte)) &* 0x100000001b3 }
        let file = cache.appendingPathComponent(String(fnv, radix: 16) + ".json")
        if let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           json["key"] as? String == track.key { return lyrics(from: json, duration: track.duration) }

        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: track.artist),
                            URLQueryItem(name: "album_name", value: track.album), URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))]
        var found = exact.url.flatMap(get) as? [String: Any]
        if found == nil || lyrics(from: found!, duration: track.duration) == nil {
            var search = URLComponents(string: "https://lrclib.net/api/search")!
            search.queryItems = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: track.artist)]
            let results = search.url.flatMap(get) as? [[String: Any]] ?? []
            found = results.first { ($0["syncedLyrics"] as? String)?.isEmpty == false } ?? results.first
        }
        guard var json = found else { return nil }
        json["key"] = track.key
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: json.filter { ["key", "syncedLyrics", "plainLyrics", "instrumental"].contains($0.key) }) {
            try? data.write(to: file)
        }
        return lyrics(from: json, duration: track.duration)
    }
}

// An original little song for --demo (and for anyone without Spotify or Music open).
enum Demo {
    static let track = Track(title: "Paper Lanterns", artist: "lyric-rain", album: "demo", duration: 64)
    static let lyrics = Lyrics(lines: [
        Line(time: 2, text: "paper lanterns on the river"),
        Line(time: 7, text: "carry every word I couldn't say"),
        Line(time: 12, text: "the rain keeps time on the window"),
        Line(time: 17, text: "and the city hums along"),
        Line(time: 22.5, text: "雨の音 · the sound of rain"),
        Line(time: 28, text: "if you're listening, let it fall"),
        Line(time: 33, text: "every line I write you"),
        Line(time: 38, text: "drifts downstream and glows"),
        Line(time: 43.5, text: "paper lanterns, paper lanterns"),
        Line(time: 49, text: "light the water, light the way"),
        Line(time: 55, text: "home"),
    ], synced: true)
}
