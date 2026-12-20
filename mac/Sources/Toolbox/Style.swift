import SwiftUI

/// Liquid Glass (macOS 26 Tahoe), auf älteren Systemen Material.
struct GlassGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer { content.glassEffect(.regular, in: .rect(cornerRadius: 18)) }
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

struct SelectedPill: View {
    var body: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(Color.accentColor.opacity(0.18)), in: .rect(cornerRadius: 14))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.15))
        }
    }
}

/// Gruppierte Liste wie in den Systemeinstellungen.
struct Section2<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(spacing: 0) { content }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct Row<Content: View>: View {
    var last = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { content }.padding(.horizontal, 12).padding(.vertical, 8)
            if !last { Divider().padding(.leading, 12) }
        }
    }
}

struct GlassButton: View {
    var title: String
    var symbol: String? = nil
    var prominent = false
    var action: () -> Void
    var body: some View {
        if #available(macOS 26.0, *) {
            if prominent {
                Button(action: action) { label }.buttonStyle(.glassProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.glass)
            }
        } else {
            Button(action: action) { label }.buttonStyle(.bordered).tint(prominent ? .accentColor : nil)
        }
    }
    var label: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(title)
        }.padding(.horizontal, 2)
    }
}

enum AppleColor {
    static let red = Color(nsColor: .systemRed)
    static let orange = Color(nsColor: .systemOrange)
    static let green = Color(nsColor: .systemGreen)
    static let blue = Color(nsColor: .systemBlue)
    static let palette: [Color] = [.blue, .green, .orange, .red, .purple, .pink, .teal, .brown]
}

extension Date {
    static var today: Date { Calendar.current.startOfDay(for: Date()) }
}
