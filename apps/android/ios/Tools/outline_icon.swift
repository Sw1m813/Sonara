// Expand the original round-capped vector strokes before importing into
// Icon Composer. Open strokes can create stray highlights in legacy exports.
import CoreGraphics
import Foundation

// The two Pulse drawables use absolute M, L and C commands.
let source = CommandLine.arguments[2]
let tokens = source.replacingOccurrences(of: "([A-Za-z])", with: " $1 ", options: .regularExpression)
var input = tokens.split { $0 == "," || $0.isWhitespace }.makeIterator()
func number() -> CGFloat {
    guard let token = input.next(), let value = Double(token), value.isFinite else {
        fatalError("Expected a numeric coordinate")
    }
    return CGFloat(value)
}
func point() -> CGPoint { CGPoint(x: number(), y: number()) }

let path = CGMutablePath()
while let command = input.next() {
    switch command {
    case "M": path.move(to: point())
    case "L": path.addLine(to: point())
    case "C":
        let first = point(), second = point()
        path.addCurve(to: point(), control1: first, control2: second)
    default: fatalError("Unsupported Pulse path command: \(command)")
    }
}

guard let width = Double(CommandLine.arguments[1]), width > 0 else {
    fatalError("Expected a positive stroke width")
}
let outline = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .miter, miterLimit: 4)
func xy(_ point: CGPoint) -> String {
    // Match the source artwork's translation to the center of the 512-unit viewBox.
    String(format: "%.4f %.4f", point.x + 256, point.y + 256)
}
var commands: [String] = []
outline.applyWithBlock { item in
    let p = item.pointee.points
    switch item.pointee.type {
    case .moveToPoint: commands.append("M\(xy(p[0]))")
    case .addLineToPoint: commands.append("L\(xy(p[0]))")
    case .addQuadCurveToPoint: commands.append("Q\(xy(p[0])) \(xy(p[1]))")
    case .addCurveToPoint: commands.append("C\(xy(p[0])) \(xy(p[1])) \(xy(p[2]))")
    case .closeSubpath: commands.append("Z")
    @unknown default: fatalError("Unsupported outline element")
    }
}
print(commands.joined(separator: " "))
