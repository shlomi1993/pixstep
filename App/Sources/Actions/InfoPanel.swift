import AppKit
import SwiftUI
import ViewerCore

/// A floating panel with the file's details. It follows the front window.
@MainActor
final class InfoPanel {
    static let shared = InfoPanel()

    private final class State: ObservableObject {
        @Published var metadata: ImageMetadata?
    }

    private let state = State()
    private var version: ImageItem.Version?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 440), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered,
            defer: true)
        panel.title = "Info"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = NSHostingView(rootView: InfoView(state: state))
        panel.setFrameAutosaveName("InfoPanel")
        return panel
    }()

    var isVisible: Bool { panel.isVisible }

    func toggle(_ item: ImageItem?) {
        if isVisible { panel.close() } else { show(item) }
    }

    func show(_ item: ImageItem?, onlyIfVisible: Bool = false) {
        guard !onlyIfVisible || isVisible else { return }
        if !isVisible { panel.orderFront(nil) }
        guard item?.version != version || state.metadata == nil else { return }
        version = item?.version
        guard let item else {
            state.metadata = nil
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let metadata = ImageMetadata(item: item)
            DispatchQueue.main.async { [weak self] in if self?.version == item.version { self?.state.metadata = metadata } }
        }
    }

    private struct InfoView: View {
        @ObservedObject var state: State

        var body: some View {
            if let metadata = state.metadata {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(metadata.sections) { section in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(section.title).font(.headline)
                                ForEach(section.rows) { row in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(row.label).foregroundStyle(.secondary).frame(width: 88, alignment: .trailing)
                                        Text(row.value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                    .font(.system(size: 12)).padding(14)
                }
            } else {
                Text("No picture").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
