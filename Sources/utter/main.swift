// utter: hold a key, speak, release; the cleaned-up text is pasted into the focused app.
// Everything runs on-device (Apple SpeechTranscriber + Foundation Models).
// Usage: utter            menu-bar app (normally launched as Utter.app)
//        utter file.wav   transcribe a file and print the result
import AppKit
import AVFoundation
import FoundationModels
import Speech

// Right Option. Change to taste: 54 = Right Command, 61 = Right Option, 62 = Right Control.
let hotkey: UInt16 = 61
let minHold = 0.3 // seconds; shorter presses are treated as accidental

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
final class Controller {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var recorder: AVAudioRecorder?
    var session: LanguageModelSession?
    var started = Date()
    var busy = false
    let island = Island()
    var meter: Timer?

    init() {
        setIcon("mic")
        let menu = NSMenu()
        menu.addItem(withTitle: "Hold Right Option to dictate", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Utter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) {
            log("Grant Accessibility to Utter in System Settings, then relaunch it.")
        }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            let (code, down) = (e.keyCode, e.modifierFlags.contains(.option))
            MainActor.assumeIsolated {
                guard code == hotkey else { return }
                down ? self?.start() : self?.stop()
            }
        }
    }

    func setIcon(_ symbol: String) {
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Utter")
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
        setIcon("mic.fill")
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

    func stop() {
        guard let r = recorder else { return }
        r.stop()
        recorder = nil
        meter?.invalidate()
        island.levels = island.levels.map { _ in 0 }
        let url = r.url
        guard Date().timeIntervalSince(started) >= minHold else {
            try? FileManager.default.removeItem(at: url)
            setIcon("mic")
            island.state = .idle
            return
        }
        busy = true
        setIcon("ellipsis")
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
            setIcon("mic")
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
