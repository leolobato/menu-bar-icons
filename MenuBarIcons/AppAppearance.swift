import AppKit
import SwiftUI

enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    @MainActor var nativeAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct MenuBarIconsPalette {
    let scheme: ColorScheme

    var canvas: Color {
        scheme == .dark
            ? Color(red: 0.105, green: 0.115, blue: 0.12)
            : Color(red: 0.945, green: 0.95, blue: 0.945)
    }

    var foreground: Color {
        scheme == .dark ? Color(white: 0.85) : Color(red: 0.19, green: 0.22, blue: 0.22)
    }

    var accent: Color {
        scheme == .dark
            ? Color(red: 0.45, green: 0.69, blue: 0.64)
            : Color(red: 0.23, green: 0.43, blue: 0.39)
    }
}
