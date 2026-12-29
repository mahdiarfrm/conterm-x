import AppKit
import CBloodPane
import CoreText

@MainActor
extension TerminalConfig {
    /// The font as the editor measures it, so that a terminal and a drawn editor have the same rows.
    func font(size: Double, scale: CGFloat) -> EditorFont {
        EditorFont(.init(family: families.first, size: size, scale: scale, wider: wider, higher: higher, features: features))
    }

    func style(_ font: EditorFont) -> cbp_style {
        let c = font.choice, cell = font.cellSize
        return cbp_style(font_size: Float(c.size), cell_width: Float(cell.width), cell_height: Float(cell.height),
                         baseline: Float(CGFloat(font.baseline) / c.scale), pad_x: Float(padding.left), pad_y: Float(padding.top),
                         scale: Float(c.scale), background_alpha: Float(opacity), dim: 0, min_contrast: Float(contrast),
                         cursor_blinks: cursorBlinks ? 1 : 0, copies_selection: copiesSelection ? 1 : 0,
                         option_is_alt: optionIsAlt.rawValue, cursor: cursor.rawValue)
    }

    /// The four faces for the library, which asks the next one in a list for what a face lacks:
    /// the other fonts of the config, then the icons.
    func faces(_ font: EditorFont) -> [CTFontDescriptor] {
        let next = families.dropFirst().map { CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: $0] as CFDictionary) }
            + [EditorFont.symbols].compactMap { $0 }
        return [EditorFont.Traits(), .bold, .italic, [.bold, .italic]].map {
            CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(font.text($0)), [kCTFontCascadeListAttribute: next] as CFDictionary)
        }
    }
}
