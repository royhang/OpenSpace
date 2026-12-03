import OpenSpaceCore
import SwiftUI

/// Renders the active 1, 2, 3, or 4 pane split hierarchy with native macOS split dividers.
struct MultiPaneContainerView: View {
    @Bindable var store: AppStore

    var body: some View {
        let panes = store.visiblePanes
        Group {
            switch store.layoutMode {
            case .single:
                if panes.indices.contains(0) {
                    paneView(panes[0])
                }

            case .dualHorizontal:
                HSplitView {
                    if panes.indices.contains(0) { paneView(panes[0]) }
                    if panes.indices.contains(1) { paneView(panes[1]) }
                }

            case .dualVertical:
                VSplitView {
                    if panes.indices.contains(0) { paneView(panes[0]) }
                    if panes.indices.contains(1) { paneView(panes[1]) }
                }

            case .tripleLeft:
                HSplitView {
                    if panes.indices.contains(0) { paneView(panes[0]) }
                    VSplitView {
                        if panes.indices.contains(1) { paneView(panes[1]) }
                        if panes.indices.contains(2) { paneView(panes[2]) }
                    }
                }

            case .tripleRight:
                HSplitView {
                    VSplitView {
                        if panes.indices.contains(0) { paneView(panes[0]) }
                        if panes.indices.contains(1) { paneView(panes[1]) }
                    }
                    if panes.indices.contains(2) { paneView(panes[2]) }
                }

            case .tripleTop:
                VSplitView {
                    if panes.indices.contains(0) { paneView(panes[0]) }
                    HSplitView {
                        if panes.indices.contains(1) { paneView(panes[1]) }
                        if panes.indices.contains(2) { paneView(panes[2]) }
                    }
                }

            case .quadGrid:
                VSplitView {
                    HSplitView {
                        if panes.indices.contains(0) { paneView(panes[0]) }
                        if panes.indices.contains(1) { paneView(panes[1]) }
                    }
                    HSplitView {
                        if panes.indices.contains(2) { paneView(panes[2]) }
                        if panes.indices.contains(3) { paneView(panes[3]) }
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func paneView(_ pane: PaneState) -> some View {
        FilePaneView(store: store, pane: pane)
            .frame(minWidth: 260, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
    }
}
