import SwiftUI

// Up and Down move the sidebar selection, Left and Right open or close subtasks, from the list, the search field or an idle window.
// Text being edited or composed, selectable text, pop-up buttons, sheets and popovers keep their own keys.
struct ListKeys: NSViewRepresentable {
    let move: (_ step: Int, _ repeating: Bool) -> Bool
    let tree: (_ open: Bool) -> Bool

    final class Monitor: NSView {
        var move: (Int, Bool) -> Bool = { _, _ in false }
        var tree: (Bool) -> Bool = { _ in false }
        private var token: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NSEvent.removeMonitor(token); self.token = nil }
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.accepts(event) else { return event }
                if [123, 124].contains(event.keyCode) { return self.tree(event.keyCode == 124) ? nil : event }
                return self.move(event.keyCode == 125 ? 1 : -1, event.isARepeat) ? nil : event
            }
        }
        private func accepts(_ event: NSEvent) -> Bool {
            guard [123, 124, 125, 126].contains(event.keyCode), let window, event.window === window, window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
            if let text = window.firstResponder as? NSTextView { 
                // Left and Right belong to the caret as soon as there is search text.
                return text.isFieldEditor && text.isEditable && !text.hasMarkedText() && (event.keyCode > 124 || text.string.isEmpty)
            }
            return !(window.firstResponder is NSPopUpButton || window.firstResponder is NSSegmentedControl)
        }
    }

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) { view.move = move; view.tree = tree }
}

// The sidebar starts at the window edge, so the pointer position is its width.
struct SidebarHandle: View {
    let total: CGFloat
    @Binding var width: Double
    @State private var hovering = false

    static func resolve(_ saved: Double, total: CGFloat) -> CGFloat {
        saved > 0 ? max(218, min(CGFloat(saved), limit(total))) : max(218, min(310, total * 0.22))
    }
    static func limit(_ total: CGFloat) -> CGFloat { min(520, total * 0.38) }

    var body: some View {
        Divider().overlay {
            Color.clear.frame(width: 9).contentShape(Rectangle())
                .onHover { inside in
                    guard inside != hovering else { return }
                    hovering = inside
                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                .onDisappear { if hovering { hovering = false; NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged {
                    width = Double(max(218, min($0.location.x, Self.limit(total))))
                })
                .onTapGesture(count: 2) { width = 0 }
                .help(L("拖动调整宽度，双击恢复默认"))
        }
    }
}
