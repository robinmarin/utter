// Menu-bar otter head ("utter" is Swedish for otter), drawn as an 18pt template image.
import AppKit

func otterIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h))
        }
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            NSBezierPath.strokeLine(from: NSPoint(x: x1, y: y1), to: NSPoint(x: x2, y: y2))
        }
        let ctx = NSGraphicsContext.current!
        NSColor.black.set()
        oval(1.2, 3.6, 3.2, 3.2).fill()   // small ears, low on the sides
        oval(13.6, 3.6, 3.2, 3.2).fill()
        oval(1, 4.5, 16, 11.5).fill()     // wide, flat head

        ctx.compositingOperation = .clear
        oval(5.2, 6.8, 1.9, 1.9).fill()   // small eyes
        oval(10.9, 6.8, 1.9, 1.9).fill()
        oval(3.6, 9.4, 5.6, 4.6).fill()   // puffy cheeks
        oval(8.8, 9.4, 5.6, 4.6).fill()

        ctx.compositingOperation = .sourceOver
        oval(7.3, 9, 3.4, 2.3).fill()     // nose
        NSBezierPath.defaultLineWidth = 0.6
        line(6.8, 11.6, 4.4, 11)          // whiskers
        line(6.8, 12.6, 4.4, 12.9)
        line(11.2, 11.6, 13.6, 11)
        line(11.2, 12.6, 13.6, 12.9)
        return true
    }
    image.isTemplate = true
    return image
}
