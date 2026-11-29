// A black pill that drops out of the notch while recording and processing.
import AppKit
import SwiftUI

@MainActor @Observable
final class Island {
    enum State { case idle, recording, processing, capturing }
    var state = State.idle
    var levels = [Float](repeating: 0, count: 16) // recent mic levels, 0...1, newest last

    let notch: CGSize
    let panel: NSPanel

    init() {
        // Use the built-in display if it has a notch; otherwise sit at the top of the main screen.
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        let top = screen.safeAreaInsets.top
        if top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            notch = CGSize(width: screen.frame.width - l.width - r.width, height: top)
        } else {
            notch = CGSize(width: 180, height: NSStatusBar.system.thickness)
        }
        let size = CGSize(width: notch.width + 120, height: notch.height + 50)
        panel = TopPanel(
            contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                                width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: IslandView(model: self))
        panel.orderFrontRegardless()
    }

    func push(_ level: Float) {
        levels.removeFirst()
        levels.append(level)
    }
}

// Borderless windows can be pushed below the menu bar; this keeps it flush with the top edge.
final class TopPanel: NSPanel {
    override func constrainFrameRect(_ r: NSRect, to _: NSScreen?) -> NSRect { r }
}

struct IslandView: View {
    let model: Island

    var body: some View {
        let open = model.state != .idle
        let n = model.notch
        ZStack {
            if model.state == .recording {
                HStack(alignment: .center, spacing: 3) {
                    ForEach(model.levels.indices, id: \.self) { i in
                        Capsule().fill(.white)
                            .frame(width: 3, height: 4 + CGFloat(model.levels[i]) * 18)
                    }
                }
                .animation(.linear(duration: 0.05), value: model.levels)
                .transition(.opacity)
            } else if model.state == .processing {
                ProgressView().controlSize(.small).transition(.opacity)
            } else if model.state == .capturing {
                Text("Press a key, combo or mouse button · Esc cancels")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .transition(.opacity)
            }
        }
        .padding(.top, n.height)
        .frame(width: open ? n.width + 100 : n.width, height: open ? n.height + 36 : n.height)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: open ? 18 : 8,
                                                       bottomTrailingRadius: open ? 18 : 8))
        .opacity(open ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(.spring(duration: 0.4, bounce: 0.3), value: model.state)
    }
}
