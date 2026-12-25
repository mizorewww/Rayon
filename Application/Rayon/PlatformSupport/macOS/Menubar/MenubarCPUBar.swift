//
//  MenubarCPUBar.swift
//  Rayon
//

#if os(macOS)
    import AppKit

    /// The still icon of a menu bar item: a vertical bar, filled as far as the
    /// server's CPU is used.
    enum MenubarCPUBar {
        /// The square most menu bar icons take; the bar stands in its middle.
        private static let size = NSSize(width: 18, height: 18)
        private static let bar = NSRect(x: 5, y: 1, width: 8, height: 16)

        /// `cpu` in percent; nil while the server does not answer: the bar is
        /// empty and struck out, unlike that of an idle server.
        static func image(cpu: Double?) -> NSImage {
            let image = NSImage(size: size, flipped: false) { _ in
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).addClip()
                NSColor.black.withAlphaComponent(0.3).setFill()
                bar.fill()
                var used = bar
                used.size.height *= min(max(cpu ?? 0, 0), 100) / 100
                NSColor.black.setFill()
                used.fill()
                NSGraphicsContext.restoreGraphicsState()

                if cpu == nil {
                    let strike = NSBezierPath()
                    strike.move(to: NSPoint(x: 2.5, y: 15.5))
                    strike.line(to: NSPoint(x: 15.5, y: 2.5))
                    strike.lineWidth = 1.5
                    strike.lineCapStyle = .round
                    NSColor.black.setStroke()
                    strike.stroke()
                }
                return true
            }
            image.isTemplate = true
            return image
        }
    }

#endif
