import Foundation

// What Windows says is playing: Spotify, the Media Player app, a browser tab, anything that shows up in
// the volume flyout. It comes from Windows' media-session API, which a small PowerShell loop asks once a
// second, printing one line each time; we keep the newest. Nothing is sent anywhere.
enum WindowsMedia {
    struct Now {
        var playing: Bool, title: String, artist: String, album: String
        var duration: Double, position: Double, app: String, at: Double
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var latest: Now?
    nonisolated(unsafe) private static var started = false
    private static let firstLine = DispatchSemaphore(value: 0)

    // The newest answer. The first call starts the helper and waits (a few seconds at most) for its first line.
    static func now() -> Now? {
        lock.lock()
        let starting = !started
        started = true
        lock.unlock()
        if starting {
            start()
            _ = firstLine.wait(timeout: .now() + 8)
        }
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    // Saves the cover of what's playing as raw pixels ("BGR\0", the row stride, then rows of blue-green-red).
    static func saveThumbnail(to file: URL, size: Int) -> Bool {
        let path = file.path.replacingOccurrences(of: "'", with: "''")
        let script = prelude + thumbnailScript.replacingOccurrences(of: "@@OUT@@", with: path)
            .replacingOccurrences(of: "@@SIZE@@", with: String(size))
        let p = powershell(script)
        p.standardOutput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    // Reads a file saveThumbnail wrote: rows of (red, green, blue), top to bottom.
    static func pixels(_ data: Data) -> (size: Int, rgb: [UInt8])? {
        let bytes = [UInt8](data)
        guard bytes.count > 8, bytes[0] == 66, bytes[1] == 71, bytes[2] == 82, bytes[3] == 0 else { return nil }
        let stride = Int(bytes[4]) | Int(bytes[5]) << 8 | Int(bytes[6]) << 16 | Int(bytes[7]) << 24
        guard stride > 0 else { return nil }
        let rows = (bytes.count - 8) / stride, size = min(rows, stride / 3)
        guard size > 0 else { return nil }
        var rgb = [UInt8](repeating: 0, count: size * size * 3)
        for y in 0..<size { for x in 0..<size {
            let s = 8 + y * stride + x * 3, d = (y * size + x) * 3
            rgb[d] = bytes[s + 2]; rgb[d + 1] = bytes[s + 1]; rgb[d + 2] = bytes[s]
        }}
        return (size, rgb)
    }

    private static func start() {
        let p = powershell(prelude + loopScript)
        let out = Pipe()
        p.standardOutput = out
        guard (try? p.run()) != nil else { firstLine.signal(); return }
        Thread {
            let handle = out.fileHandleForReading
            var buffer = [UInt8](), signalled = false
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer += chunk
                while let nl = buffer.firstIndex(of: 10) {
                    let line = String(decoding: buffer[..<nl], as: UTF8.self)
                    buffer.removeSubrange(...nl)
                    let now = parse(line)
                    lock.lock(); latest = now; lock.unlock()
                    if !signalled { signalled = true; firstLine.signal() }
                }
            }
            lock.lock(); latest = nil; lock.unlock()
            if !signalled { firstLine.signal() }
        }.start()
    }

    static func parse(_ line: String) -> Now? {
        let f = line.trimmingCharacters(in: .newlines).components(separatedBy: "\t")
        guard f.count == 7, f[0] == "Playing" || f[0] == "Paused", !f[1].isEmpty else { return nil }
        let duration = max(0, Double(f[4]) ?? 0)
        let position = max(0, min(duration > 0 ? duration : .infinity, Double(f[5]) ?? 0))
        return Now(playing: f[0] == "Playing", title: f[1], artist: f[2], album: f[3], duration: duration,
                   position: position, app: f[6], at: ProcessInfo.processInfo.systemUptime)
    }

    private static func powershell(_ script: String) -> Process {
        let root = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: root).appendingPathComponent("System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        // -EncodedCommand takes the script as base64 UTF-16, which sidesteps every quoting rule.
        let utf16 = script.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        p.arguments = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", Data(utf16).base64EncodedString()]
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        return p
    }

    // Windows PowerShell 5.1 (on every Windows 10 and 11) can call WinRT; this awaits its async calls.
    private static let prelude = #"""
    $ErrorActionPreference = 'Stop'
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    function Await($op, [Type]$type) { $task = $asTask.MakeGenericMethod($type).Invoke($null, @($op)); [void]$task.Wait(5000); $task.Result }
    $managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
    $propsType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
    $manager = Await ($managerType::RequestAsync()) $managerType

    """#

    // One line a second: state, title, artist, album, length, position (seconds), and the app's id; blank if nothing.
    private static let loopScript = #"""
    $inv = [Globalization.CultureInfo]::InvariantCulture
    function Clean($s) { if ($null -eq $s) { '' } else { "$s" -replace '[\t\r\n]', ' ' } }
    while ($true) {
        $line = ''
        try {
            $s = $manager.GetCurrentSession()
            if ($s) {
                $info = Await ($s.TryGetMediaPropertiesAsync()) $propsType
                $tl = $s.GetTimelineProperties()
                $state = $s.GetPlaybackInfo().PlaybackStatus.ToString()
                $pos = $tl.Position.TotalSeconds
                if ($state -eq 'Playing' -and $tl.LastUpdatedTime.Year -gt 2000) { $pos += ([DateTimeOffset]::Now - $tl.LastUpdatedTime).TotalSeconds }
                $line = @($state, (Clean $info.Title), (Clean $info.Artist), (Clean $info.AlbumTitle), $tl.EndTime.TotalSeconds.ToString($inv), $pos.ToString($inv), (Clean $s.SourceAppUserModelId)) -join [char]9
            }
        } catch { $line = '' }
        [Console]::Out.WriteLine($line)
        [Console]::Out.Flush()
        Start-Sleep -Milliseconds 1000
    }
    """#

    private static let thumbnailScript = #"""
    $s = $manager.GetCurrentSession()
    if (-not $s) { exit 1 }
    $info = Await ($s.TryGetMediaPropertiesAsync()) $propsType
    if (-not $info.Thumbnail) { exit 1 }
    $streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $ras = Await ($info.Thumbnail.OpenReadAsync()) $streamType
    $stream = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($ras)
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromStream($stream)
    $n = @@SIZE@@
    $format = [System.Drawing.Imaging.PixelFormat]::Format24bppRgb
    $bmp = New-Object System.Drawing.Bitmap $n, $n, $format
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.DrawImage($img, 0, 0, $n, $n)
    $g.Dispose()
    $rect = New-Object System.Drawing.Rectangle 0, 0, $n, $n
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, $format)
    $bytes = New-Object byte[] ($data.Stride * $n)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $stride = $data.Stride
    $bmp.UnlockBits($data)
    $fs = [IO.File]::Create('@@OUT@@')
    $fs.Write([byte[]](66, 71, 82, 0), 0, 4)
    $fs.Write([BitConverter]::GetBytes([int]$stride), 0, 4)
    $fs.Write($bytes, 0, $bytes.Length)
    $fs.Close()
    exit 0
    """#
}
