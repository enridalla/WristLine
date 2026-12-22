import SwiftUI
import CoreText
import UIKit

extension Font {
    /// Archivo expanded extra bold italic for titles, OFL license (WristLineDisplay-OFL.txt).
    static func display(_ size: CGFloat) -> Font {
        _ = DisplayFont.registered
        return .custom(DisplayFont.postScriptName, fixedSize: size)
    }
}

/// Registers the font on first use, so it doesn't need to be declared in Info.plist.
enum DisplayFont {
    static let postScriptName = "WristLineDisplay-ExtraBoldItalic"

    /// Same font for UIKit, needed for the large navigation bar titles.
    static func uiFont(size: CGFloat) -> UIFont {
        _ = registered
        return UIFont(name: postScriptName, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }

    /// `false` if the font file is missing, in which case the system font is used.
    static let registered: Bool = {
        guard let url = Bundle.main.url(forResource: postScriptName, withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()
}
