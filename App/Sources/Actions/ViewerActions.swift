import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ViewerCore

/// Commands that act on the current file.
extension ViewerWindowController {
    // MARK: Rotate

    /// Asks once what rotating should do, then remembers the answer.
    func rotate(by turns: Int) {
        guard model.image != nil else { return }
        guard Preferences.rotationPolicy == .ask, model.canSaveRotation, let window else { return model.rotate(by: turns) }
        let alert = NSAlert()
        alert.messageText = "Save rotations to your files?"
        alert.informativeText = """
            Pixstep can save a rotation when you move on to another picture. It changes only the orientation stored in the file, so there is no loss of quality.

            You can change this later in Settings.
            """
        alert.addButton(withTitle: "Save Rotations")
        alert.addButton(withTitle: "Only Turn the View")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: Preferences.rotationPolicy = .save
            case .alertSecondButtonReturn: Preferences.rotationPolicy = .viewOnly
            default: return
            }
            self?.model.rotate(by: turns)
        }
    }

    // MARK: Delete

    @objc func deletePicture(_ sender: Any?) {
        guard let item = model.current, let window, window.attachedSheet == nil else { return }
        guard Preferences.confirmsDelete else { return moveToTrash(item) }
        let alert = NSAlert()
        alert.messageText = "Move “\(item.name)” to the Trash?"
        alert.informativeText = "You can put it back with Undo."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { Preferences.confirmsDelete = false }
            self?.moveToTrash(item)
        }
    }

    private func moveToTrash(_ item: ImageItem) {
        do { try model.moveToTrash(item) } catch { show(error, "“\(item.name)” could not be moved to the Trash.") }
    }

    private func show(_ error: Error, _ message: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = error is ExportError ? "The picture could not be converted." : error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: Copy

    /// Copies the picture and the file, so that it can be pasted into a document or into Finder. Of a video, only the file.
    @objc func copy(_ sender: Any?) {
        guard let item = model.current else { return }
        let entry = NSPasteboardItem()
        entry.setString(item.url.absoluteString, forType: .fileURL)
        if model.image != nil, !model.isVideo { entry.setDataProvider(PictureProvider(item: item, turns: model.turns), forTypes: [.tiff]) }
        pasteboard.clearContents()
        pasteboard.writeObjects([entry])
    }

    @objc func copyPath(_ sender: Any?) {
        guard let path = model.current?.url.path else { return }
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }

    // MARK: Other apps

    @objc func revealInFinder(_ sender: Any?) { (model.current?.url).map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }

    @objc func openWith(_ sender: NSMenuItem) { (sender.representedObject as? URL).map(open(with:)) }

    func open(with app: URL) {
        guard let url = model.current?.url else { return }
        model.saveRotation()
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc func sharePicture(_ sender: Any?) {
        guard let url = model.current?.url else { return }
        NSSharingServicePicker(items: [url]).show(relativeTo: shareAnchor.bounds, of: shareAnchor, preferredEdge: .minY)
    }

    @objc func setAsDesktopPicture(_ sender: Any?) {
        guard let url = model.current?.url, let screen = window?.screen ?? NSScreen.main else { return }
        do { try NSWorkspace.shared.setDesktopImageURL(url, for: screen) } catch { show(error, "The desktop picture could not be changed.") }
    }

    // MARK: Save and export

    /// Copies the file as it is, including a rotation that is only on screen if the format can store one.
    @objc func saveAs(_ sender: Any?) {
        guard let item = model.current, let window else { return }
        let turns = model.turns
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        panel.directoryURL = item.url.deletingLastPathComponent()
        if let type = UTType(item.typeIdentifier), type != .data { panel.allowedContentTypes = [type] }
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let target = panel.url { self?.save(item, as: target, turns: turns) }
        }
    }

    /// The panel has already asked about replacing.
    func save(_ item: ImageItem, as target: URL, turns: Int) {
        if ImageExporter.isSameFile(item.url, target) { return model.saveRotation(always: true) }
        do {
            if try !ImageExporter.copy(item.url, to: target, page: item.page, quarterTurns: turns) {
                model.banner = .notice("The copy was saved without the rotation, because this kind of file can’t store one.")
            }
        } catch { show(error, "The copy could not be saved.") }
    }

    @objc func exportPicture(_ sender: Any?) {
        guard let item = model.current, let image = model.image, !model.isVideo, let window else { return }
        let turns = model.turns
        let options = ExportOptions()
        let panel = NSSavePanel()
        panel.directoryURL = item.url.deletingLastPathComponent()
        let name = item.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = image.pageCount > 1 ? "\(name) page \(item.page + 1)" : name
        panel.isExtensionHidden = false
        options.onChange = { [weak panel] format in panel?.allowedContentTypes = UTType(format.typeIdentifier).map { [$0] } ?? [] }
        options.onChange?(options.format)
        let accessory = NSHostingView(rootView: ExportOptionsView(options: options))
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let target = panel.url else { return }
            let (format, quality) = (options.format, options.quality)
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    let full = try Pictures.decoder.decode(item.url, page: item.page, maxPixel: nil)
                    try ImageExporter.export(full, metadataFrom: item.url, quarterTurns: turns, as: format, quality: quality, to: target)
                }
                DispatchQueue.main.async { if case .failure(let error) = result { self?.show(error, "The picture could not be exported.") } }
            }
        }
    }

    // MARK: Print

    @objc func printPicture(_ sender: Any?) {
        guard let item = model.current, let shown = model.image, !model.isVideo, let window else { return }
        let source = ImageDecoder.canDecodeInFull(shown.pixelSize) ? (try? Pictures.decoder.decode(item.url, page: item.page, maxPixel: nil)) ?? shown : shown
        guard let picture = ImageExporter.render(source.cgImage, quarterTurns: model.turns) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = picture.width > picture.height ? .landscape : .portrait
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let page = info.imageablePageBounds.size
        let operation = NSPrintOperation(view: PrintedPicture(picture, page: page), printInfo: info)
        operation.jobTitle = item.name
        operation.printPanel.options.formUnion([.showsOrientation, .showsPaperSize, .showsScaling])
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

/// Decodes the picture only when another app pastes it.
private final class PictureProvider: NSObject, NSPasteboardItemDataProvider {
    private let item: ImageItem
    private let turns: Int

    init(item: ImageItem, turns: Int) {
        self.item = item
        self.turns = turns
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item entry: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let image = try? Pictures.decoder.decode(item.url, page: item.page, maxPixel: 8192),
            let turned = ImageExporter.render(image.cgImage, quarterTurns: turns)
        else { return }
        entry.setData(NSBitmapImageRep(cgImage: turned).tiffRepresentation ?? Data(), forType: type)
    }
}

/// One picture on one page, as large as fits.
private final class PrintedPicture: NSView {
    private let picture: CGImage

    init(_ picture: CGImage, page: NSSize) {
        self.picture = picture
        super.init(frame: NSRect(origin: .zero, size: page))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let scale = min(bounds.width / CGFloat(picture.width), bounds.height / CGFloat(picture.height))
        let size = NSSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
        NSGraphicsContext.current?.cgContext.interpolationQuality = .high
        NSGraphicsContext.current?.cgContext.draw(
            picture, in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
    }
}

// MARK: - Export options

@MainActor
private final class ExportOptions: ObservableObject {
    @Published var format = ExportFormat.jpeg { didSet { onChange?(format) } }
    @Published var quality = 0.9
    var onChange: ((ExportFormat) -> Void)?
}

private struct ExportOptionsView: View {
    @ObservedObject var options: ExportOptions

    var body: some View {
        Form {
            Picker("Format:", selection: $options.format) { ForEach(ExportFormat.allCases) { Text($0.title).tag($0) } }.frame(width: 220)
            HStack {
                Slider(value: $options.quality, in: 0.1...1) { Text("Quality:") }.frame(width: 260)
                Text("\(Int(options.quality * 100))%").monospacedDigit().frame(width: 42, alignment: .trailing)
            }.disabled(!options.format.hasQuality)
        }.padding(16)
    }
}
