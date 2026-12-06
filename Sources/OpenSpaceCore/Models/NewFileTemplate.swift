import Foundation

/// Built-in templates for creating new files directly from context or pane menus.
public enum NewFileTemplate: String, CaseIterable, Identifiable, Sendable {
    case plainText
    case markdown
    case json
    case shellScript
    case swift
    case python
    case html

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plainText: return "纯文本 (.txt)"
        case .markdown: return "Markdown 文档 (.md)"
        case .json: return "JSON 数据 (.json)"
        case .shellScript: return "Shell 脚本 (.sh)"
        case .swift: return "Swift 源码 (.swift)"
        case .python: return "Python 脚本 (.py)"
        case .html: return "HTML 网页 (.html)"
        }
    }

    public var defaultFilename: String {
        switch self {
        case .plainText: return "未命名.txt"
        case .markdown: return "未命名.md"
        case .json: return "data.json"
        case .shellScript: return "script.sh"
        case .swift: return "Untitled.swift"
        case .python: return "script.py"
        case .html: return "index.html"
        }
    }

    public var defaultContent: String {
        switch self {
        case .plainText:
            return ""
        case .markdown:
            return "# 标题\n\n"
        case .json:
            return "{\n  \n}\n"
        case .shellScript:
            return "#!/usr/bin/env bash\nset -euo pipefail\n\n"
        case .swift:
            return "import Foundation\n\n"
        case .python:
            return "#!/usr/bin/env python3\n\n"
        case .html:
            return """
            <!doctype html>
            <html lang="zh-CN">
            <head>
              <meta charset="UTF-8" />
              <meta name="viewport" content="width=device-width, initial-scale=1.0" />
              <title>Document</title>
            </head>
            <body>
            </body>
            </html>

            """
        }
    }

    public var isExecutable: Bool {
        switch self {
        case .shellScript, .python: return true
        default: return false
        }
    }

    public var symbolName: String {
        switch self {
        case .plainText: return "doc.text"
        case .markdown: return "doc.richtext"
        case .json: return "curlybraces"
        case .shellScript: return "terminal"
        case .swift: return "swift"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .html: return "globe"
        }
    }
}
