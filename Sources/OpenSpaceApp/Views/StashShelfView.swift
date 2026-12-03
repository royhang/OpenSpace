import AppKit
import OpenSpaceCore
import SwiftUI

/// Collapsible cross-directory Stash Shelf inspired by QSpace Pro / Yoink.
struct StashShelfView: View {
    @Bindable var store: AppStore
    @LocalState private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full.fill")
                    .foregroundStyle(Color.accentColor)
                Text("暂存架")
                    .font(.caption.weight(.semibold))
                Text("(\(store.stashItems.count))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 10)

            if store.stashItems.isEmpty {
                Text("将文件拖放到此处，即可跨目录或跨窗格批量收集与传输")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.stashItems) { stash in
                            HStack(spacing: 5) {
                                Image(nsImage: FileIconCache.shared.icon(forURL: stash.url))
                                    .resizable()
                                    .frame(width: 15, height: 15)
                                Text(stash.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Button {
                                    store.removeFromStash(stash.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
                            .onDrag {
                                store.draggingURLs = [stash.url]
                                return NSItemProvider(object: stash.url as NSURL)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxWidth: .infinity)
            }

            if !store.stashItems.isEmpty {
                HStack(spacing: 6) {
                    Button("复制到当前窗格") {
                        store.copyStashToActivePane()
                    }
                    .controlSize(.small)

                    Button("移动到当前窗格") {
                        store.moveStashToActivePane()
                    }
                    .controlSize(.small)

                    Button("打包 ZIP") {
                        store.compressStashToZip()
                    }
                    .controlSize(.small)

                    Button("清空") {
                        store.clearStash()
                    }
                    .controlSize(.small)
                }
                .padding(.trailing, 10)
            }
        }
        .frame(height: 46)
        .background(
            isDropTargeted
                ? Color.accentColor.opacity(0.12)
                : Color(nsColor: .windowBackgroundColor).opacity(0.85)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            let fallback = store.draggingURLs
            loadDroppedFileURLs(from: providers) { urls in
                store.addToStash(urls: urls.isEmpty ? fallback : urls)
                store.draggingURLs = []
            }
            return true
        }
    }
}
