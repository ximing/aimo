import AppKit
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var iconName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    func next() -> AppearanceMode {
        switch self {
        case .system: .light
        case .light: .dark
        case .dark: .system
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Official Aimo design tokens aligned with Aimo Harmony native & Web palettes.
enum Theme {
    private static func dynamic(light: UInt32, dark: UInt32, alphaLight: CGFloat = 1, alphaDark: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? alphaDark : alphaLight
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    // Core surfaces (aligned with apps/harmony color.json)
    static let canvas = dynamic(light: 0xF5F6F7, dark: 0x101214)         // paper
    static let sidebar = dynamic(light: 0xF7F8F9, dark: 0x131618)        // subtle sidebar wash
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x1A1D20)        // panel / card
    static let subtleSurface = dynamic(light: 0xEFF2F4, dark: 0x25292E)  // surface_muted / inputs
    static let elevated = dynamic(light: 0xFFFFFF, dark: 0x22262B)
    static let hoverFill = dynamic(light: 0x000000, dark: 0xFFFFFF, alphaLight: 0.045, alphaDark: 0.065)

    // Borders & hairlines
    static let border = dynamic(light: 0xE6E9EC, dark: 0x2A2F35)         // line
    static let hairline = dynamic(light: 0xECEFF2, dark: 0x23282D)

    // Brand greens
    static let accent = dynamic(light: 0x0F8A56, dark: 0x18A968)         // accent
    static let link = dynamic(light: 0x0E7A4B, dark: 0x4ADE80)           // link / hashtag text
    static let accentSoft = dynamic(light: 0xE6F6EE, dark: 0x173327)     // tint
    static let accentSoftStrong = dynamic(light: 0xD3F0E1, dark: 0x1F4434)

    // Typography
    static let textPrimary = dynamic(light: 0x161B1A, dark: 0xF2F4F5)    // ink
    static let textSecondary = dynamic(light: 0x4E5957, dark: 0xB3BDBE)  // ink_secondary
    static let textTertiary = dynamic(light: 0x84908E, dark: 0x7D888A)   // muted

    // Semantic accents
    static let categoryBg = dynamic(light: 0xEAF2FF, dark: 0x1B2C47)
    static let categoryFg = dynamic(light: 0x2563EB, dark: 0x7CB3FF)
    static let warning = dynamic(light: 0xB45309, dark: 0xFBBF58)
    static let warningBg = dynamic(light: 0xFEF3E2, dark: 0x362714)
    static let danger = dynamic(light: 0xDC2626, dark: 0xF87171)
    static let dangerBg = dynamic(light: 0xFEECEC, dark: 0x3A1C1E)

    // Shadows
    static let cardShadow = dynamic(light: 0x000000, dark: 0x000000, alphaLight: 0.045, alphaDark: 0.28)
    static let floatShadow = dynamic(light: 0x000000, dark: 0x000000, alphaLight: 0.10, alphaDark: 0.42)

    // Radii
    static let cardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 10
    static let headerHeight: CGFloat = 52
}

// MARK: - Brand Logo Image

struct BrandLogoMark: View {
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 8

    var body: some View {
        Group {
            if let img = Self.cachedBrandImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.42, green: 0.80, blue: 0.26), Color(red: 0.08, green: 0.56, blue: 0.34)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("AM")
                        .font(.system(size: size * 0.42, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private static let cachedBrandImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "brand-logo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        // Fallback when running tests from repo without app bundle resources
        let devPaths = [
            FileManager.default.currentDirectoryPath + "/../client/src-tauri/icons/icon.png",
            FileManager.default.currentDirectoryPath + "/apps/client/src-tauri/icons/icon.png",
        ]
        for path in devPaths {
            if FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
                return img
            }
        }
        return nil
    }()
}

// MARK: - Unified Button Styles (Never washed out in inactive macOS windows)

struct AimoPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var compact: Bool = false
    var pill: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: pill ? 999 : (compact ? 9 : 11), style: .continuous)
        configuration.label
            .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 10)
            .background(
                Theme.accent.opacity(!isEnabled ? 0.38 : (configuration.isPressed ? 0.84 : 1.0)),
                in: shape
            )
            .contentShape(shape)
    }
}

struct AimoTintedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var compact: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(Theme.link.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6.5 : 9)
            .background(
                (configuration.isPressed ? Theme.accentSoftStrong : Theme.accentSoft),
                in: Capsule()
            )
            .contentShape(Capsule())
    }
}

struct AimoSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var compact: Bool = false
    var pill: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: pill ? 999 : (compact ? 9 : 11), style: .continuous)
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(Theme.textPrimary.opacity(isEnabled ? 1.0 : 0.45))
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6.5 : 9)
            .background(
                configuration.isPressed ? Theme.border : Theme.subtleSurface,
                in: shape
            )
            .contentShape(shape)
    }
}

struct AimoIconButton: View {
    let systemName: String
    var helpText: String = ""
    var tint: Color = Theme.textSecondary
    var active: Bool = false
    var size: CGFloat = 30
    var iconSize: CGFloat = 14
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(active ? Theme.accent : tint)
                .frame(width: size, height: size)
                .background(
                    active ? Theme.accentSoft : (hovering ? Theme.hoverFill : .clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(helpText)
    }
}

// MARK: - Date & Byte Formatters (Cached & Thread-Safe — zero per-render allocations)

enum AimoDateFormat {
    private static let lock = NSLock()
    private static let zhLocale = Locale(identifier: "zh_CN")
    private static let gregorianCalendar = Calendar(identifier: .gregorian)

    private static let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "今天 HH:mm"
        return f
    }()

    private static let yesterdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "昨天 HH:mm"
        return f
    }()

    private static let thisYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "MM.dd HH:mm"
        return f
    }()

    private static let fullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "yyyy.MM.dd HH:mm"
        return f
    }()

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = gregorianCalendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func relativeOrShort(_ ms: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let diff = Int(now.timeIntervalSince(date))
        if diff >= 0 && diff < 60 { return "刚刚" }
        if diff >= 60 && diff < 3600 { return "\(diff / 60) 分钟前" }
        let cal = Calendar.current
        lock.lock()
        defer { lock.unlock() }
        if cal.isDate(date, inSameDayAs: now) {
            return todayFormatter.string(from: date)
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
           cal.isDate(date, inSameDayAs: yesterday) {
            return yesterdayFormatter.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return thisYearFormatter.string(from: date)
        }
        return fullFormatter.string(from: date)
    }

    static func fullStamp(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        lock.lock()
        defer { lock.unlock() }
        return fullFormatter.string(from: date)
    }

    static func dayKey(_ date: Date = Date()) -> String {
        lock.lock()
        defer { lock.unlock() }
        dayKeyFormatter.timeZone = .current
        return dayKeyFormatter.string(from: date)
    }

    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
