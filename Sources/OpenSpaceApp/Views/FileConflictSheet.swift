import AppKit
import OpenSpaceCore
import SwiftUI

/// Interactive modal presented when a copy/move collides with existing destination items
/// and `settings.defaultConflictPolicy` is `.ask`.
struct FileConflictSheet: View {
    @Bindable var store: AppStore
    let session: PendingConflictSession

    @LocalState private var rememberChoice = false

    private var firstConflict: FileConflictItem? {
        session.conflicts.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 3) {
                    Text(session.conflicts.count == 1
                         ? "目标位置已存在名为“\(firstConflict?.destinationURL.lastPathComponent ?? "")”的项目"
                         : "目标位置存在 \(session.conflicts.count) 个同名冲突项目")
                        .font(.headline)
                    Text("目标文件夹：\(session.destinationDir.path)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            if let conflict = firstConflict {
                VStack(spacing: 8) {
                    comparisonRow(
                        title: "源项目（即将\(session.isMove ? "移动" : "复制")）",
                        url: conflict.sourceURL,
                        size: conflict.sourceSize,
                        date: conflict.sourceModified
                    )
                    Divider()
                    comparisonRow(
                        title: "目标已有项目",
                        url: conflict.destinationURL,
                        size: conflict.destinationSize,
                        date: conflict.destinationModified
                    )
                }
                .padding(10)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
            }

            Toggle("记住此选择并设为默认冲突策略", isOn: $rememberChoice)
                .font(.caption)

            HStack(spacing: 8) {
                Button("取消") {
                    store.cancelPendingConflict()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("跳过冲突") {
                    store.resolveConflictAndRun(policy: .skip, rememberAsDefault: rememberChoice)
                }

                Button("保留两者") {
                    store.resolveConflictAndRun(policy: .rename, rememberAsDefault: rememberChoice)
                }

                Button("替换覆盖") {
                    store.resolveConflictAndRun(policy: .overwrite, rememberAsDefault: rememberChoice)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 490)
    }

    @ViewBuilder
    private func comparisonRow(title: String, url: URL, size: Int64?, date: Date?) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: FileIconCache.shared.icon(forURL: url))
                .resizable()
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.medium))
                Text("修改时间：\(OpenSpaceFormatters.formatDetailedDate(date))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(OpenSpaceFormatters.formatBytes(size))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
