import OpenSpaceCore
import SwiftUI

/// Popover showing active and recent copy/move/archive/remote tasks.
struct TransferQueueView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("传输与操作队列")
                    .font(.headline)
                Spacer()
                if !store.transferTasks.isEmpty {
                    Button("清除已完成") {
                        store.clearFinishedTransfers()
                    }
                    .controlSize(.small)
                }
            }
            .padding(12)

            Divider()

            if store.transferTasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("当前没有传输任务")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(store.transferTasks) { task in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Image(systemName: task.kind.symbolName)
                                        .foregroundStyle(statusColor(task.status))
                                    Text(task.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    statusLabel(task.status)
                                }

                                if !task.status.isFinished {
                                    HStack(spacing: 8) {
                                        ProgressView(value: task.progress)
                                            .controlSize(.small)
                                        Button {
                                            store.cancelTransfer(id: task.id)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("取消此任务")
                                    }
                                }

                                Text(task.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(8)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(width: 340)
    }

    private func statusColor(_ status: TransferStatus) -> Color {
        switch status {
        case .queued, .running: return .accentColor
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        }
    }

    @ViewBuilder
    private func statusLabel(_ status: TransferStatus) -> some View {
        switch status {
        case .queued:
            Text("排队中").font(.caption2).foregroundStyle(.secondary)
        case .running:
            Text("进行中").font(.caption2).foregroundStyle(Color.accentColor)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption)
        case .cancelled:
            Text("已取消").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
