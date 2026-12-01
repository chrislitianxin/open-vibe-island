import CoreGraphics

/// Opened-island width from Settings → Appearance, on top of the screen's base width.
enum IslandWidthPreset: String, CaseIterable, Identifiable {
    case regular
    case wide
    case double

    var id: String { rawValue }

    var extraWidth: CGFloat {
        switch self {
        case .regular: 0
        case .wide: 300
        case .double: 600
        }
    }
}

/// Opened-island text size from Settings → Appearance.
enum IslandTextSizePreset: String, CaseIterable, Identifiable {
    case standard
    case large
    case larger

    var id: String { rawValue }

    var pointOffset: CGFloat {
        switch self {
        case .standard: 0
        case .large: 2
        case .larger: 4
        }
    }
}

/// Points added to every font in the opened island and the Desk tab. Height
/// estimates grow by `lineGrowth` per text line. AppModel sets it on the main
/// thread, and `IslandPanelView` rebuilds its content when the preset changes.
enum IslandTextScale {
    nonisolated(unsafe) static var offset: CGFloat = 0

    static var lineGrowth: CGFloat { offset * 1.25 }
}
