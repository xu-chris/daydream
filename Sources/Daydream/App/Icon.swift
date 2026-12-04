import SwiftUI

/// What stands beside a name in a list: an assistant's own logo, or an SF Symbol where there is none.
enum Icon: Sendable {
    case symbol(String)
    /// A one-colour logo in the asset catalog, drawn as a template in the colour of the text.
    case logo(ImageResource)
}

/// An `Icon` sized to sit with text of `size` points.
///
/// A logo fills its square edge to edge, while a symbol of the same point size leaves room around
/// its strokes; a logo a little larger than the type matches a symbol's weight, so logos and
/// symbols in one list look the same size. It is decoration: the name beside it says what it is.
struct IconImage: View {
    let icon: Icon
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size, weight: weight))
                .accessibilityHidden(true)
        case .logo(let resource):
            Image(resource)
                .resizable()
                .scaledToFit()
                .frame(width: size * 1.15, height: size * 1.15)
                .accessibilityHidden(true)
        }
    }
}
