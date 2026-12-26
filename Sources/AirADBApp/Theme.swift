import SwiftUI
import AppKit

enum AirTheme {
    static let windowBg = Color(nsColor: .windowBackgroundColor)
    static let cardBg = Color(nsColor: .controlBackgroundColor)
    static let subtleBg = Color(nsColor: .underPageBackgroundColor)
    static let border = Color.primary.opacity(0.09)
    static let strongBorder = Color.primary.opacity(0.16)

    static let accent = Color(red: 0.14, green: 0.49, blue: 0.92)
    static let success = Color(red: 0.13, green: 0.67, blue: 0.39)
    static let warning = Color(red: 0.88, green: 0.56, blue: 0.08)
    static let danger = Color(red: 0.86, green: 0.24, blue: 0.24)
    static let wirelessPurple = Color(red: 0.48, green: 0.34, blue: 0.92)
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}

struct MonoChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct SectionCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .background(AirTheme.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AirTheme.border, lineWidth: 1)
            )
    }
}
