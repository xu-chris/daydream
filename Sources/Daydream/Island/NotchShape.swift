@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

enum Theme {
    static let accept = Color(red: 0.2, green: 0.78, blue: 0.42)
    static let hangUp = Color(red: 0.93, green: 0.27, blue: 0.24)
    /// Your own message bubbles.
    static let mine = Color(red: 0.04, green: 0.48, blue: 0.98)
    /// The other side's bubbles: the grey of an incoming message.
    static let theirs = Color(white: 0.24)
}

/// The notch outline: shoulders that flare into the screen edge, rounded bottom corners.
struct NotchShape: Shape {
    static let shoulder: CGFloat = 7
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let s = Self.shoulder
        // Continuous ("squircle") corners like the hardware notch: each curve starts earlier than
        // a circular arc would and eases in, so there is no visible point where it begins.
        // Kept close to a true arc of `bottomRadius`, so that what sits inside at an even inset
        // (radius = bottomRadius − inset) stays concentric with it all the way round the corner.
        let k = min(bottomRadius * 1.06, rect.height * 0.9, (rect.width - 2 * s) / 2)
        let h = k * 0.42
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s),
                      control1: CGPoint(x: rect.minX + s * 0.6, y: rect.minY),
                      control2: CGPoint(x: rect.minX + s, y: rect.minY + s * 0.4))
        path.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - k))
        path.addCurve(to: CGPoint(x: rect.minX + s + k, y: rect.maxY),
                      control1: CGPoint(x: rect.minX + s, y: rect.maxY - h),
                      control2: CGPoint(x: rect.minX + s + h, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s - k, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - k),
                      control1: CGPoint(x: rect.maxX - s - h, y: rect.maxY),
                      control2: CGPoint(x: rect.maxX - s, y: rect.maxY - h))
        path.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                      control1: CGPoint(x: rect.maxX - s, y: rect.minY + s * 0.4),
                      control2: CGPoint(x: rect.maxX - s * 0.6, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
