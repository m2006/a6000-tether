import SwiftUI

/// 澜影像视觉：深炭灰底、细分割线、香槟金只用于选中态。
enum StudioTheme {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.063)
    static let panel = Color(red: 0.090, green: 0.092, blue: 0.102)
    static let elevated = Color(red: 0.130, green: 0.132, blue: 0.145)
    static let hairline = Color.white.opacity(0.08)
    static let text = Color(red: 0.94, green: 0.94, blue: 0.95)
    static let secondary = Color.white.opacity(0.46)
    static let tertiary = Color.white.opacity(0.28)
    static let accent = Color(red: 0.84, green: 0.72, blue: 0.48)
}

struct StudioHairline: View {
    var body: some View {
        Rectangle()
            .fill(StudioTheme.hairline)
            .frame(height: 0.5)
    }
}
