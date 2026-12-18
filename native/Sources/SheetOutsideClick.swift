import AppKit
import SwiftUI

/// Keep the native sheet (including its keyboard handling and accessibility).
/// Only clicks on its own blocked host window count as background clicks.
struct SheetOutsideClick: NSViewRepresentable {
    var close: () -> Void

    @MainActor final class Monitor {
        var close: () -> Void
        private var token: Any?
        private var pressedOutside = false
        init(close: @escaping () -> Void) { self.close = close }

        func attach(to anchor: NSView) {
            token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
                [weak self, weak anchor] event in
                guard let self, let sheet = anchor?.window else { return event }
                let outside = Self.isBackdrop(event, sheet: sheet)
                if event.type == .leftMouseDown {
                    self.pressedOutside = outside
                    return outside ? nil : event
                }
                guard self.pressedOutside else { return event }
                self.pressedOutside = false
                // Swallow both halves of the click. A drag out from the form,
                // or back into it, must not dismiss it or activate a board tile.
                if outside, sheet.makeFirstResponder(nil) { self.close() }
                return nil
            }
        }

        static func isBackdrop(_ event: NSEvent, sheet: NSWindow) -> Bool {
            guard let host = sheet.sheetParent, host.attachedSheet === sheet,
                  sheet.attachedSheet == nil, NSApp.modalWindow == nil,
                  let target = event.window, target === host || target === sheet
            else { return false }
            let point = target.convertPoint(toScreen: event.locationInWindow)
            return host.frame.contains(point) && !sheet.frame.contains(point)
        }

        func detach() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
            pressedOutside = false
        }
    }

    func makeCoordinator() -> Monitor { Monitor(close: close) }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.close = close }
    static func dismantleNSView(_ view: NSView, coordinator: Monitor) { coordinator.detach() }
}
