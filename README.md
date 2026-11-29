<p align="center"><img src="otter.svg" width="200" alt="A sea otter floating on its back"></p>

# Utter

Hold a key, talk, let go. Utter transcribes what you said, tidies it up and pastes it into whatever app you're typing in. Speech recognition and cleanup both run on your Mac, so nothing you say leaves it.

Utter is Swedish for otter.

## Requirements

- macOS 26 or later on Apple silicon
- Apple Intelligence turned on, for the cleanup step. Without it, Utter pastes the raw transcript.
- Xcode Command Line Tools, installed with `xcode-select --install`
- OpenSSL 3 for the one-time certificate script, installed with `brew install openssl`

## Build

```sh
./make-cert.sh   # once per Mac
./bundle.sh
open Utter.app
```

On first launch macOS asks for microphone access. Then turn on Utter under System Settings → Privacy & Security → Accessibility and relaunch it. Utter needs Accessibility to see the hotkey in other apps and to paste.

`make-cert.sh` creates a self-signed code-signing certificate called "Utter Local" in your login keychain. macOS remembers the Accessibility permission per signature, and without a stable certificate every rebuild gets a new one, so you would have to grant it again after each build. If the certificate is missing, `bundle.sh` signs ad hoc and still works.

## Use

Hold Right Option, speak, release. A black pill drops out of the notch while Utter listens and shows a spinner while it works. The text then lands wherever your cursor is.

You can also tap the shortcut once to start and tap it again to stop. That suits long dictation, and it's what mouse gestures in tools like Logi Options+ need, since they send a quick keystroke instead of a held one.

To pick a different shortcut, click the otter in the menu bar and choose Change Shortcut. Then press a modifier key on its own, a combo like ⌃⌥Space, an F-key, or any mouse button besides left and right. Utter remembers it. The shortcut still reaches the app you're in, so choose one that does nothing else there. A mouse's back button would also make your browser go back.

Utter pastes by putting the text on the clipboard and pressing ⌘V for you. It puts your previous clipboard back half a second later.

To test without the shortcut, pass an audio file and the result is printed:

```sh
Utter.app/Contents/MacOS/utter recording.wav
```

## How it works

Apple's `SpeechTranscriber` turns the audio into text. Apple's on-device language model, from the Foundation Models framework, then removes filler words and repeats, fixes punctuation, and applies spoken corrections, so "Monday, no wait, Tuesday" becomes "Tuesday". Utter makes no network requests. The only download is the speech model, which macOS fetches once on first use.

Anything under four words skips the cleanup step. It's faster and there's nothing to fix.

## Known limits

- Mac only. There is no Linux version yet.
- The first word can get cut off, because the microphone takes a moment to start.
- `bundle.sh` builds with `--build-system native`. Swift 6.4 marks that flag as deprecated, but its default build system fails without a full Xcode install.

## Icon

The otter was generated with Google Gemini and traced to vector paths with potrace.

## License

MIT. See [LICENSE](LICENSE).
