// Draws the DMG window background: a soft gradient with an arrow from Harbor to Applications.
import AppKit

let size = NSSize(width: 900, height: 420)
let image = NSImage(size: size)
image.lockFocus()
NSGradient(colors: [NSColor(calibratedRed: 0.93, green: 0.96, blue: 1, alpha: 1),
                    NSColor(calibratedRed: 0.86, green: 0.91, blue: 0.99, alpha: 1)])!
    .draw(in: NSRect(origin: .zero, size: size), angle: -90)

let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 385, y: 225)); arrow.line(to: NSPoint(x: 515, y: 225))
arrow.move(to: NSPoint(x: 497, y: 239)); arrow.line(to: NSPoint(x: 517, y: 225)); arrow.line(to: NSPoint(x: 497, y: 211))
arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.95, alpha: 0.85).setStroke()
arrow.stroke()

let style = NSMutableParagraphStyle(); style.alignment = .center
let text = NSAttributedString(string: "Drag Harbor into Applications to install", attributes: [
    .font: NSFont.systemFont(ofSize: 15, weight: .medium),
    .foregroundColor: NSColor(calibratedWhite: 0.25, alpha: 1), .paragraphStyle: style])
text.draw(in: NSRect(x: 0, y: 70, width: size.width, height: 24))
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
