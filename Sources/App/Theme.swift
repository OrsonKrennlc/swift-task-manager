import SwiftUI
import AppKit
import TaskManagerCore

/// Resolves an SF Symbol that exists on the running macOS version, falling back to older equivalents.
enum Symbol {
    static func resolve(_ candidates: String...) -> String {
        for name in candidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        return candidates.last ?? "questionmark"
    }
}

/// Semantic accent colors per performance domain. System colors adapt to light/dark and accessibility settings.
enum Palette {
    static let cpu = Color.accentColor
    static let gpu = Color.indigo
    static let memory = Color.green
    static let disk = Color.orange
    static let network = Color.blue
    static let power = Color.yellow
    static let battery = Color.mint
    static let thermal = Color.pink
    static let fan = Color.teal

    static func color(for page: SidebarPage) -> Color {
        switch page {
        case .overview: .accentColor
        case .cpu: cpu
        case .gpu: gpu
        case .memory: memory
        case .disk: disk
        case .network: network
        case .power: power
        case .battery: battery
        case .process: .accentColor
        }
    }

    static func thermalColor(_ pressure: ThermalPressure?) -> Color {
        switch pressure {
        case .nominal: .green
        case .moderate: .yellow
        case .heavy: .orange
        case .trapping: .red
        default: .secondary
        }
    }
}

/// A standard content card. Uses the system control background and a hairline separator so it sits correctly on
/// the native window material in both appearances without imitating another platform's chrome.
struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
            }
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

/// Section title used above groups of cards.
struct SectionTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
