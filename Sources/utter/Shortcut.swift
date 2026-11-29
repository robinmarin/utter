// The dictation shortcut: a lone modifier key, a key combo, or a mouse button. Saved in UserDefaults.
import AppKit

struct Shortcut: Codable {
    enum Kind: String, Codable { case modifier, key, mouse }
    var kind: Kind
    var code: Int      // key code, or mouse button number
    var mods: UInt = 0 // modifier flags, for .key
    var label: String

    static let rightOption = Shortcut(kind: .modifier, code: 61, label: "Right Option")

    static func load() -> Shortcut {
        UserDefaults.standard.data(forKey: "shortcut")
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .rightOption
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "shortcut") }
}

/// The parts of an NSEvent we need, copied out so they can be passed to main-actor code.
struct KeyEvent: Sendable {
    let type: NSEvent.EventType
    let code: Int   // key code for key events, button number for mouse events
    let mods: UInt  // ⌃⌥⇧⌘ only
    let flags: UInt // all modifier flags, to tell whether a modifier key went down or up
    let isRepeat: Bool
    let chars: String

    init(_ e: NSEvent) {
        type = e.type
        let typing = e.type == .keyDown || e.type == .keyUp
        code = typing || e.type == .flagsChanged ? Int(e.keyCode) : e.buttonNumber
        flags = e.modifierFlags.rawValue
        mods = e.modifierFlags.intersection([.control, .option, .shift, .command]).rawValue
        isRepeat = e.type == .keyDown && e.isARepeat
        chars = typing ? e.charactersIgnoringModifiers ?? "" : ""
    }

    var flagSet: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: flags) }
}

let modifierKeys: [Int: (name: String, flag: NSEvent.ModifierFlags)] = [
    54: ("Right Command", .command), 55: ("Left Command", .command),
    56: ("Left Shift", .shift), 60: ("Right Shift", .shift),
    58: ("Left Option", .option), 61: ("Right Option", .option),
    59: ("Left Control", .control), 62: ("Right Control", .control),
    63: ("Fn", .function),
]

let functionKeys: [Int: String] = [
    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
    103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
]

func comboLabel(_ e: KeyEvent) -> String {
    let m = NSEvent.ModifierFlags(rawValue: e.mods)
    let prefix = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        .filter { m.contains($0.0) }.map(\.1).joined()
    let key = functionKeys[e.code] ?? [49: "Space", 36: "Return", 48: "Tab"][e.code] ?? e.chars.uppercased()
    return prefix + key
}

func mouseLabel(_ button: Int) -> String {
    [2: "Middle mouse button", 3: "Back mouse button", 4: "Forward mouse button"][button] ?? "Mouse button \(button + 1)"
}
