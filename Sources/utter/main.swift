// utter: record, transcribe and clean up speech, all on-device.
// Usage: utter            record from the mic until Enter
//        utter file.wav   transcribe an existing file
import AVFoundation
import Foundation
import FoundationModels
import Speech

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func record() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "utter-\(getpid()).wav")
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
    ]
    let recorder = try AVAudioRecorder(url: url, settings: settings)
    guard recorder.record() else { throw NSError(domain: "utter", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not start recording (microphone permission?)"]) }
    log("Recording. Press Enter to stop.")
    _ = readLine()
    recorder.stop()
    return url
}

func transcribe(_ url: URL) async throws -> String {
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
        throw NSError(domain: "utter", code: 2, userInfo: [NSLocalizedDescriptionKey: "no on-device speech model for \(Locale.current.identifier)"])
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

func clean(_ raw: String) async throws -> String {
    // ponytail: short utterances skip the model; nothing to fix and it saves ~1s
    if raw.split(separator: " ").count < 4 { return raw }
    guard case .available = SystemLanguageModel.default.availability else {
        log("Apple Intelligence unavailable; returning raw transcript.")
        return raw
    }
    let session = LanguageModelSession(instructions: """
        You clean up dictated text. Remove filler words (um, uh, like, you know), \
        remove accidental repeated words, fix punctuation and capitalization, and apply \
        spoken self-corrections ("Monday, no wait, Tuesday" becomes "Tuesday"). \
        Keep the speaker's own words. Do not rephrase, summarize, answer questions, \
        or add anything. Output only the cleaned text.
        """)
    return try await session.respond(to: raw).content.trimmingCharacters(in: .whitespacesAndNewlines)
}

do {
    let args = CommandLine.arguments.dropFirst()
    let url = try args.first.map { URL(filePath: $0) } ?? record()
    let raw = try await transcribe(url)
    if args.isEmpty { try? FileManager.default.removeItem(at: url) }
    log("raw: \(raw)")
    print(try await clean(raw))
} catch {
    log("error: \(error.localizedDescription)")
    exit(1)
}
