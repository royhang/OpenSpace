import Foundation
import SwiftUI

@MainActor
enum OpenSpaceFormatters {
    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useAll]
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func formatBytes(_ bytes: Int64?) -> String {
        guard let bytes else { return "--" }
        return byteFormatter.string(fromByteCount: bytes)
    }

    static func formatDate(_ date: Date?) -> String {
        guard let date else { return "--" }
        return shortDateFormatter.string(from: date)
    }

    static func formatDetailedDate(_ date: Date?) -> String {
        guard let date else { return "--" }
        return dateFormatter.string(from: date)
    }

    static func finderTagColor(for tagName: String) -> Color {
        switch tagName.lowercased() {
        case "红色", "red": return .red
        case "橙色", "orange": return .orange
        case "黄色", "yellow": return .yellow
        case "绿色", "green": return .green
        case "蓝色", "blue": return .blue
        case "紫色", "purple": return .purple
        case "灰色", "gray", "grey": return .gray
        default: return .accentColor
        }
    }

    static let standardFinderTags: [(name: String, color: Color)] = [
        ("红色", .red),
        ("橙色", .orange),
        ("黄色", .yellow),
        ("绿色", .green),
        ("蓝色", .blue),
        ("紫色", .purple),
        ("灰色", .gray)
    ]
}
