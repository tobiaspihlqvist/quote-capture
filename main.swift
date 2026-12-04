import AppKit
import Compression
import ServiceManagement

// Hold ⌘ and tap C twice: the copied text is appended to the note "Quotes" in the default
// Notes folder, with the page title and URL when the front app is a browser. Nothing leaves the Mac.

let noteName = "Quotes"
let doubleTapSeconds = 0.4

let safari = "Safari"
let chromium = "Chromium"
let firefox = "Firefox"
let browsers: [String: String] = [
    "org.mozilla.firefox": firefox,
    "com.apple.Safari": safari,
    "com.apple.SafariTechnologyPreview": safari,
    "com.google.Chrome": chromium,
    "com.brave.Browser": chromium,
    "com.microsoft.edgemac": chromium,
    "company.thebrowser.Browser": chromium,
    "com.vivaldi.Vivaldi": chromium,
]

let saveToNotes = """
on run argv
    set {noteName, entry} to argv
    tell application "Notes" to tell default folder of default account
        set found to notes whose name is noteName
        if found is {} then
            make new note with properties {body:"<h1>" & noteName & "</h1><div><br></div>" & entry}
        else
            set theNote to item 1 of found
            set body of theNote to (body of theNote) & "<div><br></div>" & entry
        end if
    end tell
end run
"""

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/QuoteCapture.log")

func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

func osascript(_ script: String, _ arguments: [String] = []) -> (ok: Bool, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script] + arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { return (false, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return (process.terminationStatus == 0, output)
}

func escapeHTML(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

func browserPage(bundleID: String) -> (url: String, title: String)? {
    let tab: String
    switch browsers[bundleID] {
    case safari: tab = "return (URL of current tab) & linefeed & (name of current tab)"
    case chromium: tab = "return (URL of active tab) & linefeed & (title of active tab)"
    case firefox: return firefoxPage(bundleID: bundleID)
    default: return nil
    }
    let result = osascript("tell application id \"\(bundleID)\" to tell front window to \(tab)")
    guard result.ok else {
        log("Could not read the page from \(bundleID): \(result.output)")
        return nil
    }
    let lines = result.output.components(separatedBy: "\n")
    return (lines[0], lines.dropFirst().joined(separator: " "))
}

// Firefox can't be asked for its URL. Its session file lists every tab but is rewritten only
// about every 15 s, so a tab counts only once its title matches the front window's.
func firefoxPage(bundleID: String) -> (url: String, title: String)? {
    let window = osascript("tell application id \"\(bundleID)\" to return name of front window")
    guard window.ok, !window.output.isEmpty else {
        log("Could not read the Firefox window title: \(window.output)")
        return nil
    }
    for _ in 0..<10 {
        if let tab = firefoxTabs().first(where: { $0.title == window.output }) { return tab }
        Thread.sleep(forTimeInterval: 2)
    }
    log("No tab in the Firefox session file matches the front window's title")
    return nil
}

// Selected tabs first, the front window's before the others, then every other tab.
func firefoxTabs() -> [(url: String, title: String)] {
    let profiles = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Firefox/Profiles")
    let sessionFiles = ((try? FileManager.default.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? [])
        .map { $0.appendingPathComponent("sessionstore-backups/recovery.jsonlz4") }
    let modified = { (file: URL) in
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }
    // The file is "mozLz40\0", the decoded size as 4 little-endian bytes, then one LZ4 block of JSON.
    guard let newest = sessionFiles.max(by: { modified($0) < modified($1) }),
          let data = try? Data(contentsOf: newest), data.count > 12,
          data.prefix(8) == Data("mozLz40\0".utf8)
    else { return [] }
    let size = data[8..<12].reversed().reduce(0) { $0 << 8 | Int($1) }
    guard size > 0 else { return [] }
    var json = Data(count: size)
    let decoded = json.withUnsafeMutableBytes { output in
        data.dropFirst(12).withUnsafeBytes { input in
            compression_decode_buffer(
                output.bindMemory(to: UInt8.self).baseAddress!, size,
                input.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_LZ4_RAW)
        }
    }
    guard decoded == size,
          let session = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          var windows = session["windows"] as? [[String: Any]]
    else { return [] }
    if let front = session["selectedWindow"] as? Int, windows.indices.contains(front - 1) {
        windows.insert(windows.remove(at: front - 1), at: 0)
    }
    var selected: [(url: String, title: String)] = []
    var others: [(url: String, title: String)] = []
    for window in windows {
        let selectedIndex = (window["selected"] as? Int ?? 0) - 1
        for (index, tab) in ((window["tabs"] as? [[String: Any]]) ?? []).enumerated() {
            guard let entries = tab["entries"] as? [[String: Any]],
                  let current = tab["index"] as? Int, entries.indices.contains(current - 1),
                  let url = entries[current - 1]["url"] as? String
            else { continue }
            let page = (url: url, title: entries[current - 1]["title"] as? String ?? "")
            if index == selectedIndex { selected.append(page) } else { others.append(page) }
        }
    }
    return selected + others
}

// Notes keeps neither <blockquote> nor link targets, so the URL goes in as plain text.
func noteEntry(quote: String, appName: String, bundleID: String) -> String {
    let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
    var lines = quote.components(separatedBy: .newlines)
    if let page = browserPage(bundleID: bundleID) {
        lines += ["— \(page.title.isEmpty ? appName : page.title) · \(date)", page.url]
    } else {
        lines.append("— \(appName) · \(date)")
    }
    return lines.map { $0.isEmpty ? "<div><br></div>" : "<div>\(escapeHTML($0))</div>" }.joined()
}

func save(quote: String, appName: String, bundleID: String, to note: String = noteName) -> Bool {
    let result = osascript(saveToNotes, [note, noteEntry(quote: quote, appName: appName, bundleID: bundleID)])
    log(result.ok ? "Saved \(quote.count) characters from \(appName)" : "Notes failed: \(result.output)")
    return result.ok
}

// Command-line check without the hotkey: QuoteCapture --try <note name> <text> [browser bundle id]
let arguments = CommandLine.arguments
if arguments.count >= 4, arguments[1] == "--try" {
    let bundleID = arguments.count > 4 ? arguments[4] : ""
    let ok = save(quote: arguments[3], appName: "Command line", bundleID: bundleID, to: arguments[2])
    print(ok ? "saved" : "failed, see \(logURL.path)")
    exit(ok ? 0 : 1)
}

var lastTap: TimeInterval = 0
var changeCountBeforeFirstTap = 0
var lastSaved = ""
var eventTap: CFMachPort?

func capture(clipboardChangedSince before: Int) {
    let pasteboard = NSPasteboard.general
    guard pasteboard.changeCount != before,
          let quote = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !quote.isEmpty
    else {
        log("Nothing new was copied")
        NSSound(named: "Basso")?.play()
        return
    }
    guard quote != lastSaved else {
        log("Same text as the last capture, skipped")
        return
    }
    let app = NSWorkspace.shared.frontmostApplication
    let appName = app?.localizedName ?? ""
    let bundleID = app?.bundleIdentifier ?? ""
    DispatchQueue.global(qos: .userInitiated).async {
        let ok = save(quote: quote, appName: appName, bundleID: bundleID)
        DispatchQueue.main.async {
            if ok { lastSaved = quote }
            NSSound(named: ok ? "Pop" : "Basso")?.play()
        }
    }
}

func onEvent(_ type: CGEventType, _ event: CGEvent) {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
    case .flagsChanged:
        if !event.flags.contains(.maskCommand) { lastTap = 0 }
    case .keyDown:
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }
        let modifiers = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        let isCommandC = modifiers == .maskCommand
            && NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased() == "c"
        guard isCommandC else {
            lastTap = 0
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastTap <= doubleTapSeconds {
            lastTap = 0
            let before = changeCountBeforeFirstTap
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { capture(clipboardChangedSince: before) }
        } else {
            lastTap = now
            changeCountBeforeFirstTap = NSPasteboard.general.changeCount
        }
    default:
        break
    }
}

func startEventTap() -> Bool {
    let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
    guard let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: CGEventMask(mask),
        callback: { _, type, event, _ in
            onEvent(type, event)
            return Unmanaged.passUnretained(event)
        },
        userInfo: nil
    ) else { return false }
    eventTap = tap
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Open at login; switch it off in System Settings › General › Login Items.
if SMAppService.mainApp.status != .enabled {
    do { try SMAppService.mainApp.register() } catch { log("Could not add the login item: \(error)") }
}

let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
statusItem.button?.title = "❝"
let menu = NSMenu()
let statusLine = menu.addItem(withTitle: "Waiting for Input Monitoring permission…", action: nil, keyEquivalent: "")
statusLine.isEnabled = false
menu.addItem(.separator())
menu.addItem(withTitle: "Quit Quote Capture", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
statusItem.menu = menu

func listening() {
    statusLine.title = "Hold ⌘ and tap C twice to save to the note “\(noteName)”"
    log("Listening for ⌘C C")
}

if CGPreflightListenEventAccess(), startEventTap() {
    listening()
} else {
    log("No Input Monitoring permission yet")
    CGRequestListenEventAccess()
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { timer in
        if CGPreflightListenEventAccess(), startEventTap() {
            timer.invalidate()
            listening()
        }
    }
}

app.run()
