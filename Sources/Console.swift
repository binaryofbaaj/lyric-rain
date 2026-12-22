import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(IOKit)
import IOKit
#endif

// The few things that differ between a Mac (or Linux) terminal and a Windows console:
// raw keys, the window size, Ctrl-C, sleeping, idle time and finding programs.
// Everything else in the app is plain Swift that runs the same everywhere.
enum Console {
    // Call once at the start: on Windows this turns on colours (VT sequences) and UTF-8 output.
    static func setup() {
        #if os(Windows)
        _ = SetConsoleOutputCP(UINT(CP_UTF8))
        _ = SetConsoleCP(UINT(CP_UTF8))
        let out = GetStdHandle(STD_OUTPUT_HANDLE)
        var mode: DWORD = 0
        if GetConsoleMode(out, &mode) {
            _ = SetConsoleMode(out, mode | DWORD(ENABLE_PROCESSED_OUTPUT) | DWORD(ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        }
        #endif
    }

    static var stdoutIsTTY: Bool {
        #if os(Windows)
        return _isatty(1) != 0
        #else
        return isatty(STDOUT_FILENO) == 1
        #endif
    }

    static var stdinIsTTY: Bool {
        #if os(Windows)
        return _isatty(0) != 0
        #else
        return isatty(STDIN_FILENO) == 1
        #endif
    }

    // Keys arrive one at a time, unechoed. Returns false if stdin isn't a terminal.
    @discardableResult
    static func rawMode(_ on: Bool) -> Bool {
        #if os(Windows)
        let input = GetStdHandle(STD_INPUT_HANDLE)
        if on {
            guard GetConsoleMode(input, &savedMode) else { return false }
            // VT input: arrows, mouse clicks and the like arrive as the same escape sequences a Mac terminal sends.
            let mode = DWORD(ENABLE_VIRTUAL_TERMINAL_INPUT) | DWORD(ENABLE_WINDOW_INPUT)
            if !SetConsoleMode(input, mode) { _ = SetConsoleMode(input, DWORD(ENABLE_WINDOW_INPUT)) }
            _ = FlushConsoleInputBuffer(input)
            return true
        }
        _ = SetConsoleMode(input, savedMode)
        return true
        #else
        if on {
            guard tcgetattr(STDIN_FILENO, &saved) == 0 else { return false }
            var mode = saved
            mode.c_lflag &= ~tcflag_t(ICANON | ECHO)
            tcsetattr(STDIN_FILENO, TCSANOW, &mode)
            return true
        }
        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
        return true
        #endif
    }

    // The bytes typed since the last call, without waiting: [] if none, nil if input has closed.
    static func readKeys(max: Int = 256) -> [UInt8]? {
        #if os(Windows)
        let input = GetStdHandle(STD_INPUT_HANDLE)
        var count: DWORD = 0
        guard GetNumberOfConsoleInputEvents(input, &count) else { return nil }
        guard count > 0 else { return [] }
        var records = [INPUT_RECORD](repeating: INPUT_RECORD(), count: Int(count))
        var got: DWORD = 0
        guard ReadConsoleInputW(input, &records, count, &got) else { return nil }
        var units: [UInt16] = []
        for r in records.prefix(Int(got)) where Int(r.EventType) == Int(KEY_EVENT) {
            let k = r.Event.KeyEvent
            guard k.bKeyDown.boolValue else { continue }
            let ch = k.uChar.UnicodeChar
            for _ in 0..<Swift.max(1, Int(k.wRepeatCount)) {
                if ch != 0 { units.append(ch); continue }
                // Consoles without VT input report arrows as bare key codes: spell them the way a Mac terminal does.
                switch Int32(k.wVirtualKeyCode) {
                case VK_UP: units += [27, 91, 65]
                case VK_DOWN: units += [27, 91, 66]
                case VK_RIGHT: units += [27, 91, 67]
                case VK_LEFT: units += [27, 91, 68]
                default: break
                }
            }
        }
        return Array(String(decoding: units, as: UTF16.self).utf8)
        #else
        var item = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&item, 1, 0) > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: max)
        let n = read(STDIN_FILENO, &bytes, bytes.count)
        guard n > 0 else { return nil }
        return Array(bytes.prefix(n))
        #endif
    }

    // Columns and rows (0 if unknown), named as the POSIX winsize fields so callers read the same.
    static func windowSize() -> (ws_col: Int, ws_row: Int) {
        #if os(Windows)
        var info = CONSOLE_SCREEN_BUFFER_INFO()
        guard GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), &info) else { return (0, 0) }
        return (Int(info.srWindow.Right) - Int(info.srWindow.Left) + 1, Int(info.srWindow.Bottom) - Int(info.srWindow.Top) + 1)
        #else
        var size = winsize()
        _ = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size)
        return (Int(size.ws_col), Int(size.ws_row))
        #endif
    }

    // Ctrl-C, a closed window, or a kill request all call `handler`.
    static func onQuit(_ handler: @escaping @convention(c) (Int32) -> Void) {
        signal(SIGINT, handler)
        signal(SIGTERM, handler)
        #if os(Windows)
        signal(SIGBREAK, handler)
        #else
        signal(SIGHUP, handler)
        #endif
    }

    static func sleep(_ microseconds: Int) { Thread.sleep(forTimeInterval: Double(microseconds) / 1_000_000) }

    // Seconds since the last keyboard or mouse input anywhere on the computer (nil if the system won't say).
    static func idleSeconds() -> Double? {
        #if os(Windows)
        var info = LASTINPUTINFO()
        info.cbSize = UINT(MemoryLayout<LASTINPUTINFO>.size)
        guard GetLastInputInfo(&info) else { return nil }
        return Double(GetTickCount() &- info.dwTime) / 1000
        #elseif canImport(IOKit)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber else { return nil }
        return value.doubleValue / 1_000_000_000
        #else
        return nil
        #endif
    }

    // The full path of a program such as "git", looked up the way a shell would.
    static func find(_ program: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        #if os(Windows)
        let dirs = (env["Path"] ?? env["PATH"] ?? "").split(separator: ";").map(String.init)
        let names = [program + ".exe", program + ".cmd", program + ".bat", program]
        #else
        let dirs = ["/usr/bin", "/bin"] + (env["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]
        let names = [program]
        #endif
        for dir in dirs where !dir.isEmpty {
            for name in names {
                let path = URL(fileURLWithPath: dir).appendingPathComponent(name).path
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    // Where an app keeps files it can rebuild: ~/Library/Caches/<app> on a Mac, %LOCALAPPDATA%\<app>\Cache on Windows.
    static func cacheDirectory(_ app: String) -> URL {
        let env = ProcessInfo.processInfo.environment
        #if os(Windows)
        let base = env["LOCALAPPDATA"] ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: base).appendingPathComponent(app).appendingPathComponent("Cache")
        #else
        return URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory()).appendingPathComponent("Library/Caches/\(app)")
        #endif
    }

    #if os(Windows)
    nonisolated(unsafe) private static var savedMode: DWORD = 0
    #else
    nonisolated(unsafe) private static var saved = termios()
    #endif
}
