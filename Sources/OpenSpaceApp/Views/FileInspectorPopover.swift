import AppKit
import OpenSpaceCore
import SwiftUI

/// Detailed file inspector modal displaying metadata, Finder tags, POSIX permissions, and SHA-256 checksum.
struct FileInspectorPopover: View {
    @Bindable var store: AppStore
    let item: FileItem
    @Environment(\.dismiss) private var dismiss

    @LocalState private var info: FileInspectorInfo?
    @LocalState private var computedFolderSize: Int64?
    @LocalState private var sha256Digest: String?
    @LocalState private var isHashing = false
    @LocalState private var thumbnail: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: thumbnail ?? FileIconCache.shared.icon(for: item))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(item.kindDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    label("完整路径")
                    HStack {
                        Text(item.url.path)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.url.path, forType: .string)
                            store.showToast("已复制路径")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }

                GridRow {
                    label("体积")
                    if item.isNavigableFolder {
                        if let computedFolderSize {
                            Text("\(OpenSpaceFormatters.formatBytes(computedFolderSize))（\(computedFolderSize) 字节）")
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        let bytes = info?.exactByteSize ?? item.size ?? 0
                        Text("\(OpenSpaceFormatters.formatBytes(bytes))（\(bytes) 字节）")
                    }
                }

                GridRow {
                    label("创建时间")
                    Text(OpenSpaceFormatters.formatDetailedDate(item.creationDate))
                }

                GridRow {
                    label("修改时间")
                    Text(OpenSpaceFormatters.formatDetailedDate(item.modificationDate))
                }

                if let info {
                    GridRow {
                        label("权限 / 所有者")
                        Text("\(info.permissionsText) · \(info.ownerName)")
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                    if let target = info.symlinkTarget {
                        GridRow {
                            label("替身指向")
                            Text(target)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                }

                if let uti = item.contentTypeIdentifier {
                    GridRow {
                        label("内容类型 (UTI)")
                        Text(uti)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                }
            }
            .font(.callout)

            if case .local = item.source {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Finder 标签")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        let activeTags = store.inspectorItem?.tagNames ?? item.tagNames
                        ForEach(OpenSpaceFormatters.standardFinderTags, id: \.name) { tag in
                            let selected = activeTags.contains(tag.name)
                            Button {
                                store.toggleTag(tag.name, on: store.inspectorItem ?? item)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(tag.color)
                                        .frame(width: 9, height: 9)
                                    Text(tag.name)
                                        .font(.caption)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    selected ? tag.color.opacity(0.22) : Color(nsColor: .controlBackgroundColor),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(selected ? tag.color : Color.secondary.opacity(0.25), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !item.isNavigableFolder {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("SHA-256 校验值")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(isHashing ? "计算中..." : "计算校验值") {
                                computeHash()
                            }
                            .controlSize(.small)
                            .disabled(isHashing)
                        }
                        if let sha256Digest {
                            HStack {
                                Text(sha256Digest)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(sha256Digest, forType: .string)
                                    store.showToast("已复制 SHA-256")
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Spacer()

            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520, height: 460)
        .task {
            thumbnail = await FileIconCache.shared.thumbnail(for: item, size: 120)
            if case .local = item.source {
                info = try? store.fileService.fileInspectorMetadata(for: item.url)
                if item.isNavigableFolder {
                    computedFolderSize = await store.folderSizeService.calculateSize(of: item.url)
                }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 92, alignment: .leading)
    }

    private func computeHash() {
        isHashing = true
        let url = item.url
        Task {
            sha256Digest = try? await store.fileService.computeSHA256(for: url)
            isHashing = false
        }
    }
}
