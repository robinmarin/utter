// utter: hold a key, speak, release; the cleaned-up text is pasted into the focused app.
// Everything runs on-device (Apple SpeechTranscriber + Foundation Models).
// Usage: utter            menu-bar app (normally launched as Utter.app)
//        utter file.wav   transcribe a file and print the result
import AppKit
import AVFoundation
import FoundationModels
import Speech

// Holding the shortcut at least this long means hold-to-talk; a shorter tap starts
// recording and a second tap stops it.
let minHold = 0.3 // seconds

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

struct UtterError: LocalizedError {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

@MainActor
func transcribe(_ url: URL) async throws -> String {
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
        throw UtterError("no on-device speech model for \(Locale.current.identifier)")
    }
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
        log("Downloading speech model for \(locale.identifier) (one time)...")
        try await install.downloadAndInstall()
    }
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    async let text = transcriber.results.reduce("") { $0 + String($1.text.characters) }
    let file = try AVAudioFile(forReading: url)
    if let last = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: last)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    return try await text.trimmingCharacters(in: .whitespacesAndNewlines)
}

@MainActor
func makeSession() -> LanguageModelSession? {
    guard case .available = SystemLanguageModel.default.availability else { return nil }
    return LanguageModelSession(instructions: """
        You clean up dictated text. Remove filler words (um, uh, like, you know), \
        remove accidental repeated words, fix punctuation and capitalization, and apply \
        spoken self-corrections ("Monday, no wait, Tuesday" becomes "Tuesday"). \
        Keep the speaker's own words. Do not rephrase, summarize, answer questions, \
        or add anything. Output only the cleaned text.
        """)
}

@MainActor
func clean(_ raw: String, _ session: LanguageModelSession?) async throws -> String {
    // ponytail: short utterances skip the model; nothing to fix and it saves ~1s
    guard let session, raw.split(separator: " ").count >= 4 else { return raw }
    return try await session.respond(to: raw).content.trimmingCharacters(in: .whitespacesAndNewlines)
}

@MainActor
func paste(_ text: String) {
    let pb = NSPasteboard.general
    let saved = (pb.pasteboardItems ?? []).map { item in
        item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
    }
    pb.clearContents()
    pb.setString(text, forType: .string)
    let src = CGEventSource(stateID: .combinedSessionState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) // 9 = V
        e?.flags = .maskCommand
        e?.post(tap: .cghidEventTap)
    }
    // ponytail: fixed delay before restoring the clipboard; an app that reads the paste later than this gets the old contents
    Task {
        try? await Task.sleep(for: .milliseconds(500))
        pb.clearContents()
        pb.writeObjects(saved.map { pairs in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        })
    }
}

@MainActor
final class Controller: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var recorder: AVAudioRecorder?
    var session: LanguageModelSession?
    var started = Date()
    var busy = false
    let island = Island()
    var meter: Timer?
    var shortcut = Shortcut.load()
    var held = false    // the shortcut is physically down
    var toggled = false // recording was started with a tap and runs until the next tap
    var capturing = false
    var captureMod: Int?
    let hintItem = NSMenuItem()

    override init() {
        super.init()
        item.button?.image = otterIcon()
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        // Checked once: the shortcut monitor only works if this was granted before launch.
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)

        let menu = NSMenu()
        menu.addItem(withTitle: "About Utter", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(.separator())
        hintItem.title = hint()
        menu.addItem(hintItem)
        menu.addItem(withTitle: "Change Shortcut…", action: #selector(changeShortcut), keyEquivalent: "").target = self
        menu.addItem(withTitle: trusted ? "Accessibility: granted" : "Accessibility: missing (grant it, then relaunch)",
                     action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Utter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp, .otherMouseDown, .otherMouseUp]
        NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] e in
            let ev = KeyEvent(e)
            MainActor.assumeIsolated { self?.handle(ev) }
        }
        // Global monitors miss events while Utter itself is in front (About window open).
        NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] e in
            let ev = KeyEvent(e)
            MainActor.assumeIsolated { self?.handle(ev) }
            return e
        }
    }

    func hint() -> String { "Hold \(shortcut.label) to talk, or tap it to start and stop" }

    func handle(_ e: KeyEvent) {
        if capturing { return capture(e) }
        let s = shortcut
        switch (s.kind, e.type) {
        case (.modifier, .flagsChanged) where e.code == s.code:
            e.flagSet.contains(modifierKeys[s.code]?.flag ?? []) ? down() : up()
        case (.modifier, .keyDown) where held:
            cancel() // the modifier was part of a combo like ⌥E, not dictation
        case (.key, .keyDown) where e.code == s.code && e.mods == s.mods && !e.isRepeat:
            down()
        case (.key, .keyUp) where e.code == s.code,
             (.mouse, .otherMouseUp) where e.code == s.code:
            up()
        case (.mouse, .otherMouseDown) where e.code == s.code:
            down()
        default:
            break
        }
    }

    func down() {
        guard !held else { return }
        held = true
        if recorder != nil { return stop() } // second tap ends a tapped recording
        start()
    }

    func up() {
        guard held else { return }
        held = false
        guard recorder != nil, !toggled else { return }
        if Date().timeIntervalSince(started) < minHold { toggled = true } else { stop() }
    }

    func cancel() {
        held = false
        if !toggled { stop(discard: true) }
    }

    @objc func changeShortcut() {
        stop(discard: true) // in case a tapped recording is still running
        capturing = true
        captureMod = nil
        held = false
        island.state = .capturing
    }

    func capture(_ e: KeyEvent) {
        switch e.type {
        case .keyDown where e.code == 53 && e.mods == 0: // Esc
            finishCapture(nil)
        case .keyDown where e.mods != 0 || functionKeys[e.code] != nil:
            finishCapture(Shortcut(kind: .key, code: e.code, mods: e.mods, label: comboLabel(e)))
        case .keyDown:
            captureMod = nil // a plain letter would take over normal typing; keep waiting
        case .flagsChanged:
            guard let m = modifierKeys[e.code] else { return }
            if e.flagSet.contains(m.flag) {
                captureMod = e.code
            } else if captureMod == e.code { // pressed and released on its own
                finishCapture(Shortcut(kind: .modifier, code: e.code, label: m.name))
            }
        case .otherMouseDown:
            finishCapture(Shortcut(kind: .mouse, code: e.code, label: mouseLabel(e.code)))
        default:
            break
        }
    }

    func finishCapture(_ s: Shortcut?) {
        capturing = false
        if let s {
            shortcut = s
            s.save()
            hintItem.title = hint()
        }
        island.state = .idle
    }

    @objc func about() {
        let credits = NSMutableAttributedString(
            string: "Dictation that stays on your Mac. Speech recognition and cleanup run on-device with Apple's own models.\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(string: "github.com/robinmarin/utter", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .link: URL(string: "https://github.com/robinmarin/utter")!]))
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        credits.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: credits.length))
        NSApp.activate() // accessory apps don't come to the front on their own
        NSApp.orderFrontStandardAboutPanel(options: [.applicationIcon: otterIcon(height: 64, tint: .labelColor), .credits: credits])
    }

    func start() {
        guard recorder == nil, !busy else { return }
        let url = FileManager.default.temporaryDirectory.appending(path: "utter-\(getpid()).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ]
        guard let r = try? AVAudioRecorder(url: url, settings: settings), r.record() else {
            log("could not start recording (microphone permission?)")
            return
        }
        recorder = r
        started = Date()
        island.state = .recording
        r.isMeteringEnabled = true
        meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let r = self.recorder else { return }
                r.updateMeters()
                // averagePower is dB, about -50 (quiet room) to 0 (loud)
                self.island.push(max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50)))
            }
        }
        session = makeSession()
        session?.prewarm() // load the model while the user is still talking
    }

    func stop(discard: Bool = false) {
        guard let r = recorder else { return }
        r.stop()
        recorder = nil
        toggled = false
        meter?.invalidate()
        island.levels = island.levels.map { _ in 0 }
        let url = r.url
        guard !discard, Date().timeIntervalSince(started) >= minHold else {
            try? FileManager.default.removeItem(at: url)
            island.state = .idle
            return
        }
        busy = true
        island.state = .processing
        Task {
            do {
                let raw = try await transcribe(url)
                log("raw: \(raw)")
                let text = try await clean(raw, session)
                if !text.isEmpty { paste(text) }
            } catch {
                log("error: \(error.localizedDescription)")
            }
            try? FileManager.default.removeItem(at: url)
            busy = false
            island.state = .idle
        }
    }
}

if let path = CommandLine.arguments.dropFirst().first {
    do {
        let raw = try await transcribe(URL(filePath: path))
        log("raw: \(raw)")
        print(try await clean(raw, makeSession()))
        exit(0)
    } catch {
        log("error: \(error.localizedDescription)")
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
app.run()
