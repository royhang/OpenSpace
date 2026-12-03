import Foundation

/// Multi-pane split layout modes inspired by QSpace Pro.
public enum PaneLayoutMode: String, Codable, CaseIterable, Sendable {
    case single
    case dualHorizontal
    case dualVertical
    case tripleLeft
    case tripleRight
    case tripleTop
    case quadGrid

    public var visiblePaneCount: Int {
        switch self {
        case .single:
            return 1
        case .dualHorizontal, .dualVertical:
            return 2
        case .tripleLeft, .tripleRight, .tripleTop:
            return 3
        case .quadGrid:
            return 4
        }
    }

    public var displayName: String {
        switch self {
        case .single: return "单窗格"
        case .dualHorizontal: return "左右双窗格"
        case .dualVertical: return "上下双窗格"
        case .tripleLeft: return "三窗格（左主）"
        case .tripleRight: return "三窗格（右主）"
        case .tripleTop: return "三窗格（上主）"
        case .quadGrid: return "四窗格"
        }
    }

    public var symbolName: String {
        switch self {
        case .single: return "rectangle"
        case .dualHorizontal: return "rectangle.split.2x1"
        case .dualVertical: return "rectangle.split.1x2"
        case .tripleLeft: return "rectangle.lefthalf.inset.filled"
        case .tripleRight: return "rectangle.righthalf.inset.filled"
        case .tripleTop: return "rectangle.tophalf.inset.filled"
        case .quadGrid: return "rectangle.split.2x2"
        }
    }
}
