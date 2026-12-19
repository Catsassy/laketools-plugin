// LakeTools — DynamicLake plugin
// แท็บ: Mic Mute · Close All · Quick Notes · Translate (TH⇄EN) · Screenshot (CleanShot X + QR)
// Build: ./build.sh  (macOS 14+, Xcode Command Line Tools)

import AppKit
import ApplicationServices
import CoreAudio
import Foundation
import ImageIO
import Vision

// MARK: - Logging (~/Library/Application Support/LakeTools/laketools.log)

let supportDir: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LakeTools", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}()
let logURL = supportDir.appendingPathComponent("laketools.log")

func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    FileHandle.standardError.write(("[LakeTools] " + line).data(using: .utf8)!)
    let fm = FileManager.default
    if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 300_000 {
        try? fm.removeItem(at: logURL)
    }
    if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    }
}

// MARK: - Socket link (4-byte big-endian length + UTF-8 JSON)

final class Link {
    let fd: Int32
    private let writeQueue = DispatchQueue(label: "laketools.write")

    init?(path: String) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < cap else { close(fd); return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let fdCopy = fd
        let r = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fdCopy, $0, len) }
        }
        if r != 0 { close(fd); return nil }
    }

    @discardableResult
    func send(_ obj: [String: Any]) -> Int {
        guard let body = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else {
            log("JSON encode failed"); return 0
        }
        let n = UInt32(body.count)
        var frame = Data([UInt8((n >> 24) & 0xff), UInt8((n >> 16) & 0xff), UInt8((n >> 8) & 0xff), UInt8(n & 0xff)])
        frame.append(body)
        let payload = frame
        let fdCopy = fd
        writeQueue.async {
            payload.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var off = 0
                while off < raw.count {
                    let w = write(fdCopy, base.advanced(by: off), raw.count - off)
                    if w <= 0 { log("socket closed (write)"); exit(0) }
                    off += w
                }
            }
        }
        return body.count
    }

    func startReading(_ handler: @escaping ([String: Any]) -> Void) {
        let fdCopy = fd
        Thread.detachNewThread {
            func readExact(_ n: Int) -> Data? {
                var buf = [UInt8](repeating: 0, count: n)
                var off = 0
                while off < n {
                    let r = buf.withUnsafeMutableBytes { read(fdCopy, $0.baseAddress!.advanced(by: off), n - off) }
                    if r <= 0 { return nil }
                    off += r
                }
                return Data(buf)
            }
            while true {
                guard let h = readExact(4) else { log("socket closed (read)"); exit(0) }
                let len = Int(h[0]) << 24 | Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
                guard len > 0, len < 4_000_000, let body = readExact(len) else { continue }
                if let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
                    DispatchQueue.main.async { handler(obj) }
                }
            }
        }
    }
}

// MARK: - Strings (ไทย / อังกฤษ ตามภาษาเครื่อง)

let isThai = (Locale.preferredLanguages.first ?? "").hasPrefix("th")
func T(_ th: String, _ en: String) -> String { isThai ? th : en }

// MARK: - Component helpers

typealias J = [String: Any]

func text(_ s: String, style: String? = nil, weight: String? = nil, tint: String? = nil) -> J {
    var o: J = ["type": "text", "text": s.isEmpty ? " " : s]
    if let style { o["style"] = style }
    if let weight { o["weight"] = weight }
    if let tint { o["tint"] = tint }
    return o
}
func sym(_ name: String, size: Int? = nil, tint: String? = nil, action: String? = nil, tip: String? = nil) -> J {
    var o: J = ["type": "image", "source": "sfSymbol", "systemImage": name]
    if let size { o["size"] = size }
    if let tint { o["tint"] = tint }
    if let action { o["actionID"] = action }
    if let tip { o["title"] = short(tip, 40) }
    return o
}
func plainButton(_ symbol: String, _ action: String, tint: String = "gray", size: Int = 16) -> J {
    ["type": "button", "systemImage": symbol, "actionID": action, "shape": "plain", "tint": tint, "size": size]
}
func pillButton(_ title: String, _ action: String, symbol: String? = nil, tint: String = "blue", destructive: Bool = false) -> J {
    var o: J = ["type": "button", "title": short(title, 30), "actionID": action, "shape": "roundedRect", "tint": tint]
    if let symbol { o["systemImage"] = symbol }
    if destructive { o["role"] = "destructive" }
    return o
}
func hstack(_ c: [J], spacing: Int? = nil) -> J {
    var o: J = ["type": "hstack", "children": Array(c.prefix(16))]
    if let spacing { o["spacing"] = spacing }
    return o
}
func vstack(_ c: [J], spacing: Int? = nil, alignment: String = "leading") -> J {
    var o: J = ["type": "vstack", "children": Array(c.prefix(16)), "alignment": alignment]
    if let spacing { o["spacing"] = spacing }
    return o
}
func scroll(_ c: [J], spacing: Int = 6) -> J {
    ["type": "scroll", "softFade": "both", "spacing": spacing, "children": Array(c.prefix(50))]
}
func spacer(_ length: Int? = nil) -> J {
    var o: J = ["type": "spacer"]
    if let length { o["length"] = length }
    return o
}
func countComponents(_ c: [J]) -> Int {
    c.reduce(0) { acc, j in acc + 1 + countComponents((j["children"] as? [J]) ?? []) }
}

func short(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }
func oneLine(_ s: String, _ n: Int = 80) -> String {
    short(s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " "), n)
}
/// ตัดข้อความเป็นหลายบรรทัด (text ใน lake แสดงได้บรรทัดเดียว)
func wrap(_ s: String, width: Int, maxLines: Int) -> [String] {
    var lines: [String] = []
    for para in s.components(separatedBy: .newlines) where !para.trimmingCharacters(in: .whitespaces).isEmpty {
        var cur = ""
        for word in para.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            var w = word
            while w.count > width {                     // คำยาว / ภาษาไทยที่ไม่มีช่องว่าง
                if !cur.isEmpty { lines.append(cur); cur = "" }
                lines.append(String(w.prefix(width))); w = String(w.dropFirst(width))
            }
            if cur.isEmpty { cur = w }
            else if cur.count + 1 + w.count <= width { cur += " " + w }
            else { lines.append(cur); cur = w }
        }
        if !cur.isEmpty { lines.append(cur) }
    }
    if lines.count > maxLines {
        lines = Array(lines.prefix(maxLines))
        lines[maxLines - 1] = String(lines[maxLines - 1].prefix(max(1, width - 1))) + "…"
    }
    return lines
}

func iconB64(_ path: String?, px: Int, cache: inout [String: String]) -> String {
    let key = "\(path ?? "-")|\(px)"
    if let c = cache[key] { return c }
    let img: NSImage = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage()
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "" }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    let b64 = rep.representation(using: .png, properties: [:])?.base64EncodedString() ?? ""
    cache[key] = b64
    return b64
}

// MARK: - CoreAudio (ไมโครโฟน)

enum Audio {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                     _ elem: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: elem)
    }

    static func get<V>(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ initial: V) -> V? {
        var a = a
        guard AudioObjectHasProperty(obj, &a) else { return nil }
        var v = initial
        var size = UInt32(MemoryLayout<V>.size)
        let err = withUnsafeMutableBytes(of: &v) { buf in
            AudioObjectGetPropertyData(obj, &a, 0, nil, &size, buf.baseAddress!)
        }
        return err == noErr ? v : nil
    }

    static func settable(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
        var a = a
        guard AudioObjectHasProperty(obj, &a) else { return false }
        var s: DarwinBoolean = false
        return AudioObjectIsPropertySettable(obj, &a, &s) == noErr && s.boolValue
    }

    @discardableResult
    static func set<V>(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ value: V) -> Bool {
        var a = a
        guard settable(obj, a) else { return false }
        var v = value
        let err = withUnsafeBytes(of: &v) { buf in
            AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<V>.size), buf.baseAddress!)
        }
        return err == noErr
    }

    static var defaultInput: AudioDeviceID? {
        let id = get(system, addr(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal), AudioDeviceID(0))
        return (id ?? 0) == 0 ? nil : id
    }

    static func name(_ dev: AudioDeviceID) -> String {
        var a = addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &name) == noErr, let n = name else { return "Microphone" }
        return n.takeRetainedValue() as String
    }

    static func inputDevices() -> [AudioDeviceID] {
        var a = addr(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { dev in
            var sa = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
            var s: UInt32 = 0
            return AudioObjectGetPropertyDataSize(dev, &sa, 0, nil, &s) == noErr && s > 0
        }
    }

    static func setDefaultInput(_ dev: AudioDeviceID) {
        set(system, addr(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal), dev)
    }

    static func muteAddr() -> AudioObjectPropertyAddress { addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput) }

    static func hwMute(_ dev: AudioDeviceID) -> Bool? {
        guard settable(dev, muteAddr()) else { return nil }
        return get(dev, muteAddr(), UInt32(0)).map { $0 != 0 }
    }

    /// ระดับเสียงเข้า 0…1 (ลอง element main ก่อน แล้วค่อยช่อง 1)
    static func volume(_ dev: AudioDeviceID) -> Float32? {
        for el in [kAudioObjectPropertyElementMain, 1] {
            if let v = get(dev, addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el), Float32(0)) { return v }
        }
        return nil
    }

    static func canSetVolume(_ dev: AudioDeviceID) -> Bool {
        [kAudioObjectPropertyElementMain, 1].contains {
            settable(dev, addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, $0))
        }
    }

    static func setVolume(_ dev: AudioDeviceID, _ v: Float32) {
        let v = max(0, min(1, v))
        if set(dev, addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain), v) { return }
        for el: AudioObjectPropertyElement in [1, 2] {
            set(dev, addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el), v)
        }
    }
}

// MARK: - Persistent state

struct Note: Codable { var id: Int; var text: String; var pinned: Bool; var date: Date }
struct Translation: Codable { var source: String; var result: String; var target: String; var date: Date }
struct State: Codable {
    var lastTab = "mic"
    var savedVolume: Float32 = 0.75
    var keepBundles: [String] = []
    var notes: [Note] = []
    var nextNoteID = 1
    var translations: [Translation] = []
}

// MARK: - Plugin

final class LakeTools {
    let link: Link
    let env = ProcessInfo.processInfo.environment
    let features: Set<String>
    let fm = FileManager.default
    var state = State()
    var stateURL: URL { supportDir.appendingPathComponent("state.json") }

    // settings
    var startTab = "last"
    var micIndicator = true
    var autoCopyTranslation = true
    var shotAction = ""          // "" = ตามค่าใน CleanShot
    var settingsMTime: Date?

    // runtime
    var tab = "mic"
    var lakeVisible = false
    var renderPending = false
    var lakeSeq = 0
    var iconCache: [String: String] = [:]
    var micSnapshot = ""
    var micActivityShown = false
    var confirmQuit = false
    var translating = false
    var trError: String?
    var qrResult: String?

    let tabs: [(id: String, symbol: String, title: String)] = [
        ("mic", "mic.fill", T("ไมโครโฟน", "Microphone")),
        ("close", "xmark.square", T("ปิดแอปทั้งหมด", "Close All Apps")),
        ("notes", "note.text", T("โน้ตด่วน", "Quick Notes")),
        ("tr", "character.bubble", T("แปล ไทย ⇄ อังกฤษ", "Translate TH ⇄ EN")),
        ("shot", "camera.viewfinder", T("แคปหน้าจอ", "Screenshot")),
    ]

    init(link: Link) {
        self.link = link
        features = Set((ProcessInfo.processInfo.environment["DYNAMICLAKE_PLUGIN_FEATURES"] ?? "")
            .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) })
    }

    var hasLayout: Bool { features.contains("lakeLayout") }

    func start() {
        log("start; features=\(features.sorted().joined(separator: ",")) ax=\(AXIsProcessTrusted())")
        loadState()
        loadSettings()
        tab = startTab == "last" ? state.lastTab : startTab
        link.startReading { [weak self] m in self?.handle(m) }

        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.pollMic() }
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.loadSettings() { self.updateMicActivity(); self.scheduleRender() }
        }
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                if self?.tab == "close" { self?.scheduleRender() }
            }
        }
        micSnapshot = micKey()
        updateMicActivity()
        render()
    }

    // MARK: state & settings

    func loadState() {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let d = try? Data(contentsOf: stateURL), let s = try? dec.decode(State.self, from: d) { state = s }
    }
    func saveState() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(state) { try? d.write(to: stateURL, options: .atomic) }
    }

    @discardableResult
    func loadSettings() -> Bool {
        var values: [String: Any]?
        if let p = env["DYNAMICLAKE_PLUGIN_SETTINGS_PATH"] {
            let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date
            if settingsMTime != nil, m == settingsMTime { return false }
            settingsMTime = m
            if let d = fm.contents(atPath: p), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                values = o["values"] as? [String: Any]
            }
        }
        if values == nil, let s = env["DYNAMICLAKE_PLUGIN_SETTINGS_JSON"], let d = s.data(using: .utf8),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            values = (o["values"] as? [String: Any]) ?? o
        }
        guard let v = values else { return false }
        let old = "\(startTab)|\(micIndicator)|\(autoCopyTranslation)|\(shotAction)"
        if let s = v["startTab"] as? String {
            let map = ["Last Used": "last", "Microphone": "mic", "Close All": "close", "Quick Notes": "notes",
                       "Translate": "tr", "Screenshot": "shot"]
            startTab = map[s] ?? "last"
        }
        if let b = v["micIndicator"] as? Bool { micIndicator = b }
        if let b = v["autoCopyTranslation"] as? Bool { autoCopyTranslation = b }
        if let s = v["shotAction"] as? String {
            let map = ["CleanShot Default": "", "Copy": "copy", "Save": "save", "Annotate": "annotate", "Pin": "pin", "Upload": "upload"]
            shotAction = map[s] ?? ""
        }
        return old != "\(startTab)|\(micIndicator)|\(autoCopyTranslation)|\(shotAction)"
    }

    // MARK: messages

    func handle(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "action":
            handleAction(m["actionID"] as? String ?? "", value: (m["value"] as? NSNumber)?.doubleValue)
        case "lakeOpened":
            lakeVisible = true; confirmQuit = false; scheduleRender()
        case "lakeClosed":
            lakeVisible = false; confirmQuit = false
        case "response":
            if let ok = m["ok"] as? Bool, !ok { log("response error: \(m)") }
        case "error":
            log("error: \(m["error"] ?? m)")
        default: break
        }
    }

    func handleAction(_ a: String, value: Double?) {
        log("action \(a)")
        let p = a.split(separator: ":", maxSplits: 2).map(String.init)
        guard p.count >= 2 else { return }
        let arg = p.count > 2 ? p[2] : ""
        switch (p[0], p[1]) {
        case ("tab", _):
            tab = p[1]; state.lastTab = tab; saveState(); confirmQuit = false; scheduleRender()

        // Mic
        case ("mic", "toggle"): toggleMic()
        case ("mic", "vol"):
            if let dev = Audio.defaultInput, let value {
                Audio.setVolume(dev, Float32(value))
                if value > 0.02 { state.savedVolume = Float32(value); saveState() }
                pollMic(force: true)
            }
        case ("mic", "dev"):
            if let id = UInt32(arg) { Audio.setDefaultInput(AudioDeviceID(id)); pollMic(force: true) }

        // Close all
        case ("close", "ask"): requestAccessibilityIfNeeded(); confirmQuit = true; scheduleRender()
        case ("close", "cancel"): confirmQuit = false; scheduleRender()
        case ("close", "confirm"): confirmQuit = false; quitAll()
        case ("close", "one"):
            requestAccessibilityIfNeeded()
            if let pid = Int32(arg), let app = NSRunningApplication(processIdentifier: pid) { quitGracefully(app) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.scheduleRender() }
        case ("close", "force"):
            if let pid = Int32(arg), let app = NSRunningApplication(processIdentifier: pid) {
                let ok = app.forceTerminate()
                log("forceTerminate \(app.localizedName ?? "?") pid=\(pid) -> \(ok)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.scheduleRender() }
        case ("close", "keep"):
            if let pid = Int32(arg), let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier {
                if let i = state.keepBundles.firstIndex(of: bid) { state.keepBundles.remove(at: i) } else { state.keepBundles.append(bid) }
                saveState(); scheduleRender()
            }

        // Notes
        case ("note", "new"):
            promptText(title: T("โน้ตด่วน", "Quick Note"), message: T("พิมพ์โน้ต:", "Type a note:"), initial: "") { s in
                guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                self.addNote(s)
                self.flash(id: "note", symbol: "note.text", tint: "yellow", message: T("บันทึกโน้ตแล้ว", "Note saved") + ": " + oneLine(s, 50))
            }
        case ("note", "clip"):
            if let s = NSPasteboard.general.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                addNote(String(s.prefix(20_000)))
            }
        case ("note", "copy"):
            if let n = note(arg) { copy(n.text) }
        case ("note", "edit"):
            if let n = note(arg) {
                promptText(title: T("แก้ไขโน้ต", "Edit Note"), message: T("แก้ไขโน้ต:", "Edit note:"), initial: n.text) { s in
                    guard let s, let i = self.state.notes.firstIndex(where: { $0.id == n.id }) else { return }
                    self.state.notes[i].text = s; self.saveState(); self.scheduleRender()
                }
            }
        case ("note", "pin"):
            if let i = state.notes.firstIndex(where: { String($0.id) == arg }) {
                state.notes[i].pinned.toggle(); saveState(); scheduleRender()
            }
        case ("note", "del"):
            state.notes.removeAll { String($0.id) == arg }; saveState(); scheduleRender()

        // Translate
        case ("tr", "clip"):
            if let s = NSPasteboard.general.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                translate(String(s.prefix(1_800)), announce: false)
            } else { trError = T("คลิปบอร์ดไม่มีข้อความ", "Clipboard has no text"); scheduleRender() }
        case ("tr", "type"):
            promptText(title: T("แปลภาษา", "Translate"), message: T("พิมพ์ข้อความ (ไทย หรือ อังกฤษ):", "Type text (Thai or English):"), initial: "") { s in
                guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                self.translate(String(s.prefix(1_800)), announce: true)
            }
        case ("tr", "copy"):
            if let i = Int(arg), i < state.translations.count { copy(state.translations[i].result) }
        case ("tr", "src"):
            if let i = Int(arg), i < state.translations.count { copy(state.translations[i].source) }
        case ("tr", "clear"):
            state.translations.removeAll(); saveState(); scheduleRender()

        // Screenshot
        case ("shot", "qr"): scanQR()
        case ("shot", _): cleanShot(p[1])
        case ("qr", "copy"): if let q = qrResult { copy(q) }
        case ("qr", "open"):
            if let q = qrResult, let u = URL(string: q), ["http", "https"].contains(u.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(u); closeLake() }   // only web links, never file:// or app schemes from an untrusted QR
        default: break
        }
    }

    // MARK: helpers

    func closeLake() {
        if hasLayout { link.send(["schemaVersion": 1, "type": "closeLake", "requestID": "close-lake"]) }
    }

    func copy(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents(); pb.setString(s, forType: .string)
    }

    /// กล่องให้พิมพ์ข้อความ (lake ไม่มีช่องพิมพ์) — ใช้ display dialog ของ macOS
    func promptText(title: String, message: String, initial: String, done: @escaping (String?) -> Void) {
        closeLake()
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = [
                "-e", "on run argv",
                "-e", "activate",
                "-e", "set r to display dialog (item 2 of argv) default answer (item 3 of argv) with title (item 1 of argv) buttons {\"\(T("ยกเลิก", "Cancel"))\", \"\(T("ตกลง", "OK"))\"} default button 2 cancel button 1",
                "-e", "return text returned of r",
                "-e", "end run",
                title, message, initial,
            ]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out; p.standardError = err
            do { try p.run() } catch { log("osascript failed: \(error)"); DispatchQueue.main.async { done(nil) }; return }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            var s = String(data: data, encoding: .utf8) ?? ""
            if s.hasSuffix("\n") { s.removeLast() }
            if p.terminationStatus != 0 {
                let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if !e.contains("-128") { log("dialog exit \(p.terminationStatus): \(e)") }   // -128 = กดยกเลิก
            }
            DispatchQueue.main.async { done(p.terminationStatus == 0 ? s : nil) }
        }
    }

    /// แจ้งผลสั้น ๆ ที่ notch (ใช้ตอน lake ปิดอยู่) แล้วหายเอง
    func flash(id: String, symbol: String, tint: String, message: String, seconds: Int = 4) {
        var cmd: J = [
            "schemaVersion": 1, "requestID": "flash-\(id)", "type": "create", "activityID": "flash-\(id)",
            "priority": "high", "size": "small",
            "surfaces": [
                "compactLiveActivity": ["leftSlot": sym(symbol, tint: tint), "rightSlot": ["type": "status", "status": "success", "tint": tint]],
                "sneakPeek": ["leftSlot": sym(symbol, tint: tint), "center": text(short(message, 80), style: "marquee")],
            ],
        ]
        if features.contains("presentSneakPeek") { cmd["presentSneakPeek"] = min(10, max(1, seconds)) }
        link.send(cmd)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds + 2)) {
            self.link.send(["schemaVersion": 1, "requestID": "dismiss-\(id)", "type": "dismiss", "activityID": "flash-\(id)"])
        }
    }

    // MARK: Mic

    func isMuted(_ dev: AudioDeviceID) -> Bool {
        if let m = Audio.hwMute(dev) { return m }
        return (Audio.volume(dev) ?? 1) < 0.01
    }

    func toggleMic() {
        guard let dev = Audio.defaultInput else { return }
        let muted = isMuted(dev)
        if Audio.hwMute(dev) != nil {
            Audio.set(dev, Audio.muteAddr(), UInt32(muted ? 0 : 1))
            // บางอุปกรณ์ mute แล้ว volume ยังเป็น 0 จากรอบก่อน
            if muted, (Audio.volume(dev) ?? 1) < 0.01 { Audio.setVolume(dev, max(0.3, state.savedVolume)) }
        } else if Audio.canSetVolume(dev) {
            if muted {
                Audio.setVolume(dev, max(0.3, state.savedVolume))
            } else {
                if let v = Audio.volume(dev), v > 0.02 { state.savedVolume = v; saveState() }
                Audio.setVolume(dev, 0)
            }
        } else {
            log("device \(Audio.name(dev)) supports neither mute nor volume")
        }
        pollMic(force: true)
    }

    func micKey() -> String {
        guard let dev = Audio.defaultInput else { return "none" }
        return "\(dev)|\(isMuted(dev))|\(Int((Audio.volume(dev) ?? -1) * 100))|\(Audio.inputDevices().count)"
    }

    func pollMic(force: Bool = false) {
        let k = micKey()
        if k != micSnapshot || force {
            micSnapshot = k
            updateMicActivity()
            scheduleRender()   // แท็บไมค์และ DynaGlance ใช้สถานะนี้
        }
    }

    func updateMicActivity() {
        let muted = Audio.defaultInput.map(isMuted) ?? false
        if muted && micIndicator {
            let icon = sym("mic.slash.fill", tint: "red", action: "mic:toggle", tip: T("เปิดไมค์", "Unmute"))
            link.send([
                "schemaVersion": 1, "requestID": "mic-act", "type": micActivityShown ? "update" : "create",
                "activityID": "mic-muted", "priority": "low", "size": "small",
                "surfaces": [
                    "compactLiveActivity": ["leftSlot": icon, "rightSlot": ["type": "status", "status": "paused", "tint": "red"]],
                    "extraLiveActivity": ["leftSlot": sym("mic.slash.fill", tint: "red")],
                    "sneakPeek": [
                        "leftSlot": sym("mic.slash.fill", tint: "red"),
                        "center": text(T("ปิดไมค์อยู่", "Microphone muted")),
                        "rightSlot": ["type": "button", "title": T("เปิดไมค์", "Unmute"), "actionID": "mic:toggle",
                                      "shape": "roundedRect", "tint": "red"],
                    ],
                ],
            ])
            micActivityShown = true
        } else if micActivityShown {
            link.send(["schemaVersion": 1, "requestID": "mic-dismiss", "type": "dismiss", "activityID": "mic-muted"])
            micActivityShown = false
        }
    }

    // MARK: Close all

    func isProtected(_ app: NSRunningApplication) -> Bool {
        let bid = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? ""
        return bid == "com.apple.finder" || name.localizedCaseInsensitiveContains("DynamicLake")
            || bid.localizedCaseInsensitiveContains("dynamiclake") || app.processIdentifier == getpid()
    }

    func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && !isProtected($0) }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    func axChildren(_ el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success,
              let a = v as? [AXUIElement] else { return [] }
        return a
    }

    /// กดเมนู "Quit" (⌘Q) ของแอปนั้นผ่าน Accessibility — เหมือนผู้ใช้เลือกเมนูเอง แอปจะถามให้บันทึกงานตามปกติ
    func axQuit(_ app: NSRunningApplication) -> String {
        guard AXIsProcessTrusted() else { return "accessibility not granted" }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var mb: CFTypeRef?
        let e = AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString, &mb)
        guard e == .success, let mbRef = mb else { return "no menu bar (err \(e.rawValue))" }
        let top = axChildren(mbRef as! AXUIElement)
        guard top.count > 1 else { return "menu bar empty" }
        for menu in axChildren(top[1]) {            // top[0] = เมนู Apple, top[1] = เมนูชื่อแอป
            for item in axChildren(menu) {
                var c: CFTypeRef?, m: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXMenuItemCmdCharAttribute as CFString, &c)
                AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &m)
                if (c as? String)?.uppercased() == "Q", ((m as? NSNumber)?.intValue ?? 0) == 0 {
                    let r = AXUIElementPerformAction(item, kAXPressAction as CFString)
                    return "pressed Quit menu item (err \(r.rawValue))"
                }
            }
        }
        return "Quit menu item not found"
    }

    /// ขอปิดแบบปกติ: กดเมนู Quit ผ่าน Accessibility ทันที (terminate() ไม่มีผลใน plugin ของ DynamicLake)
    func quitGracefully(_ app: NSRunningApplication) {
        let name = app.localizedName ?? "?"
        let r = axQuit(app)
        log("axQuit \(name) pid=\(app.processIdentifier): \(r)")
        if !r.hasPrefix("pressed") {                // สำรอง เผื่อแอปไม่มีเมนู Quit มาตรฐาน
            log("terminate \(name) -> \(app.terminate())")
        }
    }

    func requestAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted(), features.contains("permissions") else { return }
        link.send(["schemaVersion": 1, "type": "requestPermission", "requestID": "perm-ax", "permission": "accessibility"])
    }

    func quitAll() {
        let targets = runningApps().filter { !state.keepBundles.contains($0.bundleIdentifier ?? "") }
        log("quit all: \(targets.compactMap(\.localizedName).joined(separator: ", "))")
        for app in targets { quitGracefully(app) }
        closeLake()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let left = targets.filter { !$0.isTerminated }.count
            log("quit all result: \(targets.count - left)/\(targets.count) closed")
            self.flash(id: "close", symbol: "xmark.square", tint: left == 0 ? "green" : "orange",
                       message: left == 0 ? T("ปิดแอปครบ \(targets.count) ตัว", "Closed \(targets.count) apps")
                                          : T("ปิดแล้ว \(targets.count - left) ตัว, ยังเหลือ \(left) ตัว (รอบันทึกงาน)",
                                              "Closed \(targets.count - left), \(left) still open (unsaved work?)"))
            self.scheduleRender()
        }
    }

    // MARK: Notes

    func note(_ id: String) -> Note? { state.notes.first { String($0.id) == id } }

    func addNote(_ s: String) {
        state.notes.append(Note(id: state.nextNoteID, text: s, pinned: false, date: Date()))
        state.nextNoteID += 1
        saveState(); scheduleRender()
    }

    var sortedNotes: [Note] {
        state.notes.sorted { a, b in a.pinned != b.pinned ? a.pinned : a.date > b.date }
    }

    // MARK: Translate (Google Translate, ไม่ต้องใช้ key)

    func isMostlyThai(_ s: String) -> Bool {
        let letters = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        let thai = letters.filter { (0x0E00...0x0E7F).contains($0.value) }.count
        return Double(thai) / Double(letters.count) > 0.3
    }

    func translate(_ src: String, announce: Bool) {
        let target = isMostlyThai(src) ? "en" : "th"
        translating = true; trError = nil; scheduleRender()
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"), URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target), URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: src),
        ]
        // "+" ใน query จะถูกอ่านเป็นช่องว่าง ต้องเข้ารหัสเอง
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var req = URLRequest(url: comps.url!, timeoutInterval: 12)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, error in
            var result: String?
            if let data, let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
               let segs = arr.first as? [Any] {
                result = segs.compactMap { ($0 as? [Any])?.first as? String }.joined()
            }
            DispatchQueue.main.async {
                self.translating = false
                guard let r = result, !r.isEmpty else {
                    self.trError = T("แปลไม่สำเร็จ", "Translation failed") + (error.map { ": \($0.localizedDescription)" } ?? "")
                    log("translate failed: \(error?.localizedDescription ?? "bad response")")
                    self.scheduleRender(); return
                }
                self.state.translations.insert(Translation(source: src, result: r, target: target, date: Date()), at: 0)
                if self.state.translations.count > 20 { self.state.translations.removeLast(self.state.translations.count - 20) }
                self.saveState()
                if self.autoCopyTranslation { self.copy(r) }
                if announce {
                    self.flash(id: "tr", symbol: "character.bubble", tint: "cyan", message: oneLine(r, 80), seconds: 6)
                }
                self.scheduleRender()
            }
        }.resume()
    }

    // MARK: Screenshot (CleanShot X URL scheme) + QR

    var cleanShotInstalled: Bool {
        guard let u = URL(string: "cleanshot://capture-area") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: u) != nil
    }

    func cleanShot(_ mode: String) {
        let commands = ["area": "capture-area", "full": "capture-fullscreen", "window": "capture-window",
                        "prev": "capture-previous-area", "scroll": "scrolling-capture", "ocr": "capture-text",
                        "record": "record-screen", "allinone": "all-in-one"]
        guard let cmd = commands[mode] else { return }
        let withAction = ["capture-area", "capture-fullscreen", "capture-window", "capture-previous-area"].contains(cmd)
        var s = "cleanshot://\(cmd)"
        if withAction && !shotAction.isEmpty { s += "?action=\(shotAction)" }
        closeLake()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {   // รอให้ lake หุบก่อน จะได้ไม่ติดในภาพ
            guard let u = URL(string: s) else { return }
            if !NSWorkspace.shared.open(u) { log("cannot open \(s) — is CleanShot X installed?") }
        }
    }

    func scanQR() {
        closeLake()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("laketools-qr-\(Int(Date().timeIntervalSince1970)).png")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-i", "-x", tmp.path]          // ลากเลือกพื้นที่, ไม่มีเสียงชัตเตอร์
            do { try p.run(); p.waitUntilExit() } catch { log("screencapture failed: \(error)"); return }
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard let src = CGImageSourceCreateWithURL(tmp as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }   // กด Esc = ไม่มีไฟล์
            let req = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: img, options: [:])
            try? handler.perform([req])
            let payloads = (req.results ?? []).compactMap { $0.payloadStringValue }
            DispatchQueue.main.async {
                if let first = payloads.first {
                    self.qrResult = first
                    self.copy(first)
                    self.flash(id: "qr", symbol: "qrcode", tint: "green",
                               message: T("คัดลอกแล้ว: ", "Copied: ") + oneLine(first, 70), seconds: 6)
                } else {
                    self.flash(id: "qr", symbol: "qrcode", tint: "orange", message: T("ไม่พบ QR code", "No QR code found"))
                }
                self.scheduleRender()
            }
        }
    }

    // MARK: Rendering

    func scheduleRender() {
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.renderPending = false
            self?.render()
        }
    }

    func tabBar() -> J {
        var items: [J] = tabs.map { t in
            sym(t.symbol, size: 18, tint: t.id == tab ? "cyan" : "gray", action: "tab:\(t.id)", tip: t.title)
        }
        items.append(spacer())
        items.append(text(tabs.first { $0.id == tab }?.title ?? "", weight: "semibold"))
        return hstack(items, spacing: 16)
    }

    func micBody() -> [J] {
        guard let dev = Audio.defaultInput else {
            return [text(T("ไม่พบไมโครโฟน", "No microphone found"), tint: "gray")]
        }
        let muted = isMuted(dev)
        var body: [J] = [
            hstack([
                sym(muted ? "mic.slash.circle.fill" : "mic.circle.fill", size: 52, tint: muted ? "red" : "green",
                    action: "mic:toggle", tip: muted ? T("เปิดไมค์", "Unmute") : T("ปิดไมค์", "Mute")),
                vstack([
                    text(muted ? T("ปิดไมค์อยู่", "Muted") : T("ไมค์เปิดอยู่", "Mic is on"), style: "large", weight: "bold",
                         tint: muted ? "red" : "green"),
                    text(oneLine(Audio.name(dev), 40), style: "compact", tint: "gray"),
                    text(T("คลิกไอคอนเพื่อสลับ · ปิดได้ทุกแอป", "Click the icon to toggle · works in every app"), style: "compact", tint: "gray"),
                ], spacing: 2),
                spacer(),
            ], spacing: 12),
        ]
        if Audio.canSetVolume(dev) {
            let v = Double(Audio.volume(dev) ?? 0)
            body.append(["type": "progress", "id": "mic-vol", "value": v, "draggable": true, "actionID": "mic:vol",
                         "leftText": T("เสียงเข้า", "Input"), "rightText": "\(Int(v * 100))%", "tint": muted ? "red" : "green"])
        }
        let devs = Audio.inputDevices()
        if devs.count > 1 {
            let rows: [J] = devs.prefix(8).map { d in
                hstack([
                    plainButton(d == dev ? "checkmark.circle.fill" : "circle", "mic:dev:\(d)", tint: d == dev ? "cyan" : "gray"),
                    text(oneLine(Audio.name(d), 50), style: "compact"),
                    spacer(),
                ], spacing: 6)
            }
            body.append(scroll(rows, spacing: 4))
        }
        return body
    }

    func closeBody() -> [J] {
        let apps = runningApps()
        let quitCount = apps.filter { !state.keepBundles.contains($0.bundleIdentifier ?? "") }.count
        var body: [J] = []
        if !AXIsProcessTrusted() {
            body.append(text(T("ต้องเปิดสิทธิ์ Accessibility ให้ DynamicLake จึงจะปิดแอปได้", "DynamicLake needs Accessibility to quit apps"),
                             style: "compact", tint: "orange"))
        }
        if confirmQuit {
            body.append(hstack([
                sym("exclamationmark.triangle.fill", size: 16, tint: "orange"),
                text(T("ปิด \(quitCount) แอป? งานที่ยังไม่บันทึกแอปจะถามก่อน", "Quit \(quitCount) apps? Apps will ask to save first"),
                     style: "compact", tint: "orange"),
                spacer(),
                pillButton(T("ยกเลิก", "Cancel"), "close:cancel", tint: "gray"),
                pillButton(T("ปิดเลย", "Quit"), "close:confirm", tint: "red", destructive: true),
            ], spacing: 8))
        } else {
            body.append(hstack([
                text(T("เปิดอยู่ \(apps.count) แอป · จะปิด \(quitCount)", "\(apps.count) open · \(quitCount) will quit"),
                     style: "compact", tint: "gray"),
                spacer(),
                pillButton(T("ปิดทั้งหมด", "Quit All"), "close:ask", symbol: "xmark.circle", tint: "red"),
            ], spacing: 8))
        }
        let shown = Array(apps.prefix(18))
        var rows: [J] = shown.map { app in
            let kept = state.keepBundles.contains(app.bundleIdentifier ?? "")
            var r = hstack([
                ["type": "image", "source": "inlineData", "mimeType": "image/png",
                 "base64Data": iconB64(app.bundleURL?.path, px: 32, cache: &iconCache), "size": 16],
                text(oneLine(app.localizedName ?? "App", 40), style: "compact", tint: kept ? "gray" : nil),
                spacer(),
                plainButton(kept ? "lock.fill" : "lock.open", "close:keep:\(app.processIdentifier)",
                            tint: kept ? "yellow" : "gray", size: 14),
                plainButton("xmark.circle", "close:one:\(app.processIdentifier)", tint: "gray", size: 14),
            ], spacing: 6)
            r["id"] = "app-\(app.processIdentifier)"
            r["contextMenu"] = [
                ["title": T("ปิดแอป", "Quit"), "systemImage": "xmark.circle", "actionID": "close:one:\(app.processIdentifier)"],
                ["title": T("บังคับปิด (งานไม่ถูกบันทึก)", "Force Quit (unsaved work is lost)"), "systemImage": "bolt.fill",
                 "actionID": "close:force:\(app.processIdentifier)", "role": "destructive"],
            ]
            return r
        }
        if apps.count > shown.count { rows.append(text(T("+ อีก \(apps.count - shown.count) แอป", "+ \(apps.count - shown.count) more"), style: "compact", tint: "gray")) }
        if apps.isEmpty { rows.append(text(T("ไม่มีแอปเปิดอยู่", "No apps open"), style: "compact", tint: "gray")) }
        body.append(scroll(rows, spacing: 4))
        return body
    }

    func notesBody() -> [J] {
        var body: [J] = [
            hstack([
                text(T("\(state.notes.count) โน้ต", "\(state.notes.count) notes"), style: "compact", tint: "gray"),
                spacer(),
                pillButton(T("จาก Clipboard", "From Clipboard"), "note:clip", symbol: "doc.on.clipboard", tint: "gray"),
                pillButton(T("โน้ตใหม่", "New Note"), "note:new", symbol: "square.and.pencil", tint: "yellow"),
            ], spacing: 8),
        ]
        let notes = sortedNotes
        var rows: [J] = notes.prefix(25).map { n in
            var r = hstack([
                sym(n.pinned ? "pin.fill" : "note.text", size: 14, tint: n.pinned ? "yellow" : "gray"),
                text(oneLine(n.text, 70)),
                spacer(),
                plainButton("doc.on.doc", "note:copy:\(n.id)", size: 14),
            ], spacing: 6)
            r["id"] = "note-\(n.id)"
            r["contextMenu"] = [
                ["title": T("คัดลอก", "Copy"), "systemImage": "doc.on.doc", "actionID": "note:copy:\(n.id)"],
                ["title": T("แก้ไข", "Edit"), "systemImage": "pencil", "actionID": "note:edit:\(n.id)"],
                ["title": n.pinned ? T("เลิกปักหมุด", "Unpin") : T("ปักหมุด", "Pin"),
                 "systemImage": n.pinned ? "pin.slash" : "pin", "actionID": "note:pin:\(n.id)"],
                ["title": T("ลบ", "Delete"), "systemImage": "trash", "actionID": "note:del:\(n.id)", "role": "destructive"],
            ]
            r["drag"] = ["text": String(n.text.prefix(20_000))]
            return r
        }
        if notes.isEmpty {
            rows.append(text(T("ยังไม่มีโน้ต — กด \"โน้ตใหม่\" เพื่อพิมพ์", "No notes yet — press \"New Note\" to type one"),
                             style: "compact", tint: "gray"))
        }
        body.append(scroll(rows, spacing: 5))
        return body
    }

    func translateBody() -> [J] {
        var body: [J] = [
            hstack([
                text(T("ไทย ⇄ อังกฤษ (ตรวจภาษาเอง)", "Thai ⇄ English (auto)"), style: "compact", tint: "gray"),
                spacer(),
                pillButton(T("แปล Clipboard", "Translate Clipboard"), "tr:clip", symbol: "doc.on.clipboard", tint: "gray"),
                pillButton(T("พิมพ์…", "Type…"), "tr:type", symbol: "keyboard", tint: "cyan"),
            ], spacing: 8),
        ]
        var rows: [J] = []
        if translating {
            rows.append(["type": "progress", "tint": "cyan"])
        }
        if let e = trError { rows.append(text(e, style: "compact", tint: "orange")) }
        if let latest = state.translations.first {
            var block: [J] = wrap(latest.result, width: 52, maxLines: 6).map { text($0, weight: "medium") }
            block += wrap(latest.source, width: 70, maxLines: 2).map { text($0, style: "compact", tint: "gray") }
            block.append(hstack([
                pillButton(T("คัดลอกคำแปล", "Copy Result"), "tr:copy:0", symbol: "doc.on.doc", tint: "cyan"),
                pillButton(T("คัดลอกต้นฉบับ", "Copy Source"), "tr:src:0", tint: "gray"),
            ], spacing: 8))
            var v = vstack(block, spacing: 3)
            v["drag"] = ["text": latest.result]
            rows.append(v)
            for (i, t) in state.translations.enumerated().dropFirst().prefix(10) {
                var r = hstack([
                    sym("arrow.turn.down.right", size: 12, tint: "gray"),
                    text(oneLine(t.result, 60), style: "compact"),
                    spacer(),
                    plainButton("doc.on.doc", "tr:copy:\(i)", size: 14),
                ], spacing: 6)
                r["id"] = "tr-\(i)"
                r["contextMenu"] = [
                    ["title": T("คัดลอกคำแปล", "Copy Result"), "systemImage": "doc.on.doc", "actionID": "tr:copy:\(i)"],
                    ["title": T("คัดลอกต้นฉบับ", "Copy Source"), "systemImage": "text.quote", "actionID": "tr:src:\(i)"],
                    ["title": T("ล้างประวัติ", "Clear History"), "systemImage": "trash", "actionID": "tr:clear", "role": "destructive"],
                ]
                rows.append(r)
            }
        } else if !translating {
            rows.append(text(T("คัดลอกข้อความแล้วกด \"แปล Clipboard\" หรือกด \"พิมพ์…\"",
                               "Copy text and press \"Translate Clipboard\", or press \"Type…\""), style: "compact", tint: "gray"))
        }
        body.append(scroll(rows, spacing: 6))
        return body
    }

    func shotBody() -> [J] {
        func tile(_ symbol: String, _ label: String, _ action: String, tint: String = "white") -> J {
            vstack([sym(symbol, size: 26, tint: tint, action: action, tip: label),
                    text(label, style: "compact", tint: "gray")], spacing: 4, alignment: "center")
        }
        let row1 = hstack([
            tile("rectangle.dashed", T("เฉพาะส่วน", "Area"), "shot:area", tint: "cyan"), spacer(),
            tile("display", T("ทั้งจอ", "Fullscreen"), "shot:full", tint: "cyan"), spacer(),
            tile("macwindow", T("หน้าต่าง", "Window"), "shot:window"), spacer(),
            tile("arrow.counterclockwise.circle", T("ส่วนเดิม", "Previous"), "shot:prev"),
        ], spacing: 0)
        let row2 = hstack([
            tile("qrcode.viewfinder", T("สแกน QR", "Scan QR"), "shot:qr", tint: "green"), spacer(),
            tile("text.viewfinder", T("ดึงข้อความ", "OCR Text"), "shot:ocr", tint: "yellow"), spacer(),
            tile("arrow.up.and.down.text.horizontal", T("เลื่อนยาว", "Scrolling"), "shot:scroll"), spacer(),
            tile("record.circle", T("อัดจอ", "Record"), "shot:record", tint: "red"),
        ], spacing: 0)
        var body: [J] = [spacer(4), row1, spacer(6), row2]
        if !cleanShotInstalled {
            body.append(text(T("ไม่พบ CleanShot X — ใช้ได้แค่สแกน QR", "CleanShot X not found — only QR scan works"),
                             style: "compact", tint: "orange"))
        }
        if let q = qrResult {
            var r: [J] = [sym("qrcode", size: 14, tint: "green"), text(oneLine(q, 50), style: "compact"), spacer(),
                          plainButton("doc.on.doc", "qr:copy", size: 14)]
            if let u = URL(string: q), u.scheme != nil { r.append(plainButton("safari", "qr:open", tint: "cyan", size: 14)) }
            body.append(hstack(r, spacing: 6))
        }
        return body
    }

    func glance() -> J {
        let dev = Audio.defaultInput
        let muted = dev.map(isMuted) ?? false
        return [
            "hideHeader": true,
            "content": [
                hstack([
                    sym(muted ? "mic.slash.circle.fill" : "mic.circle.fill", size: 30, tint: muted ? "red" : "green",
                        action: "mic:toggle", tip: muted ? T("เปิดไมค์", "Unmute") : T("ปิดไมค์", "Mute")),
                    text(muted ? T("ปิดไมค์อยู่", "Muted") : T("ไมค์เปิด", "Mic on"), weight: "semibold", tint: muted ? "red" : nil),
                    spacer(),
                ], spacing: 8),
                hstack([
                    plainButton("rectangle.dashed", "shot:area", tint: "cyan", size: 20),
                    plainButton("display", "shot:full", tint: "cyan", size: 20),
                    plainButton("qrcode.viewfinder", "shot:qr", tint: "green", size: 20),
                    plainButton("text.viewfinder", "shot:ocr", tint: "yellow", size: 20),
                ], spacing: 14),
                hstack([
                    plainButton("square.and.pencil", "note:new", tint: "yellow", size: 20),
                    plainButton("character.bubble", "tr:clip", tint: "cyan", size: 20),
                    plainButton("keyboard", "tr:type", tint: "cyan", size: 20),
                ], spacing: 14),
            ],
        ]
    }

    func render() {
        lakeSeq += 1
        guard hasLayout else {
            link.send(["schemaVersion": 1, "requestID": "lake-\(lakeSeq)", "type": "lake",
                       "lake": ["title": text("LakeTools"), "subtitle": text("Update DynamicLake to use this plugin")]])
            return
        }
        var content: [J] = [tabBar()]
        switch tab {
        case "close": content += closeBody()
        case "notes": content += notesBody()
        case "tr":    content += translateBody()
        case "shot":  content += shotBody()
        default:      content += micBody()
        }
        let n = countComponents(content)
        if n > 160 { log("component budget exceeded (\(n)) on tab \(tab)") }
        let cmd: J = ["schemaVersion": 1, "requestID": "lake-\(lakeSeq)", "type": "lake",
                      "lake": ["hideHeader": true, "content": Array(content.prefix(16)), "glance": glance()]]
        let bytes = link.send(cmd)
        if lakeSeq <= 2 { log("lake bytes=\(bytes) components=\(n) tab=\(tab)") }
    }
}

// MARK: - main

guard let sockPath = ProcessInfo.processInfo.environment["DYNAMICLAKE_JSON_SOCKET"] else {
    log("DYNAMICLAKE_JSON_SOCKET is missing — launch the plugin from DynamicLake.")
    exit(1)
}
guard let link = Link(path: sockPath) else {
    log("Cannot connect to \(sockPath)")
    exit(1)
}
let plugin = LakeTools(link: link)
plugin.start()
RunLoop.main.run()
