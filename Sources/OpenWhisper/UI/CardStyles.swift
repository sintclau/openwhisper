import AppKit
import SwiftUI

/// OpenWhisper brand colours (the app icon's gradient).
enum Brand {
    static let light = Color(red: 0x5E / 255, green: 0x9B / 255, blue: 0xFF / 255)
    static let dark = Color(red: 0x2F / 255, green: 0x6B / 255, blue: 0xF2 / 255)
    /// Solid colour for tints (buttons, toggles, sliders, selection marks).
    static let color = Color(red: 0x3F / 255, green: 0x7F / 255, blue: 0xF8 / 255)
    static let gradient = LinearGradient(colors: [light, dark], startPoint: .top, endPoint: .bottom)
    /// Left-to-right variant for wide shapes (level meters, progress).
    static let horizontal = LinearGradient(colors: [light, dark], startPoint: .leading, endPoint: .trailing)
}

extension ShapeStyle where Self == Color {
    /// Subtle fill used by cards and tiles.
    static var cardFill: Color { Color(nsColor: .quaternarySystemFill) }
}

/// Liquid Glass card shared by tiles, transcript cards, queue rows and the link field.
struct CardBackground: ViewModifier {
    var radius: CGFloat = 16
    var highlighted = false
    /// Interactive glass reacts to hover and press itself (for clickable cards).
    var interactive = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .contentShape(shape)
            .glassEffect(.regular.tint(highlighted ? Brand.color.opacity(0.12) : nil).interactive(interactive), in: shape)
    }
}

extension View {
    func cardBackground(radius: CGFloat = 16, highlighted: Bool = false, interactive: Bool = false) -> some View {
        modifier(CardBackground(radius: radius, highlighted: highlighted, interactive: interactive))
    }
}

/// Button style for cards: interactive glass (hover glow, press response).
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .cardBackground(interactive: true)
            .scaleEffect(configuration.isPressed ? 0.99 : 1)
    }
}

/// Accent rounded square with a white SF Symbol (the transcript waveform badge).
struct AccentIconTile: View {
    let systemImage: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// Centered, width-limited scroll container used by the card-based pages.
struct PageScroll<Content: View>: View {
    var maxWidth: CGFloat = 1100
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: maxWidth, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Splits items into "Astăzi", "Ieri", "Săptămâna aceasta" and "Mai devreme", keeping input order.
enum DayGroups {
    static func group<T>(_ items: [T], date: (T) -> Date, now: Date = Date()) -> [(title: String, items: [T])] {
        let cal = Calendar.current
        func title(_ d: Date) -> String {
            if cal.isDateInToday(d) { return "Astăzi" }
            if cal.isDateInYesterday(d) { return "Ieri" }
            if let week = cal.dateInterval(of: .weekOfYear, for: now), week.contains(d) { return "Săptămâna aceasta" }
            return "Mai devreme"
        }
        var result: [(title: String, items: [T])] = []
        for item in items {
            let t = title(date(item))
            if let i = result.firstIndex(where: { $0.title == t }) { result[i].items.append(item) }
            else { result.append((t, [item])) }
        }
        return result
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

struct DayHeader: View {
    let title: String
    var body: some View {
        Text(title).font(.headline).foregroundStyle(.secondary).padding(.leading, 6).padding(.top, 8)
    }
}
