import AppKit
import ViewerCore

/// The menu bar. Commands go to the front window through the responder chain.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        for menu in [app, file, edit, view, picture, playback, go, window, help] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }

    private typealias Viewer = ViewerWindowController

    private static func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0)
        -> NSMenuItem
    {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        return item
    }

    private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        return menu
    }

    private static func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func key(_ code: Int) -> String { String(UnicodeScalar(UInt32(code))!) }

    private static var app: NSMenu {
        let services = NSMenu(title: "Services")
        NSApp.servicesMenu = services
        return menu(
            "Pixstep",
            [
                item("About Pixstep", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
                .separator(),
                item("Settings…", #selector(AppDelegate.showSettings(_:)), ","),
                .separator(),
                submenu("Services", services),
                .separator(),
                item("Hide Pixstep", #selector(NSApplication.hide(_:)), "h"),
                item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
                item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
                .separator(),
                item("Quit Pixstep", #selector(NSApplication.terminate(_:)), "q"),
            ])
    }

    private static let recentFiles = RecentFilesMenu()
    private static let openWith = OpenWithMenu()

    private static var file: NSMenu {
        menu(
            "File",
            [
                item("Open…", #selector(AppDelegate.openDocument(_:)), "o"),
                submenu("Open Recent", recentFiles.menu),
                submenu("Open With", openWith.menu),
                .separator(),
                item("Close", #selector(NSWindow.performClose(_:)), "w"),
                item("Save As…", #selector(Viewer.saveAs(_:)), "s", [.command, .shift]),
                item("Export…", #selector(Viewer.exportPicture(_:)), "e", [.command, .shift]),
                .separator(),
                item("Share…", #selector(Viewer.sharePicture(_:))),
                item("Reveal in Finder", #selector(Viewer.revealInFinder(_:)), "r", [.command, .shift]),
                item("Get Info", #selector(Viewer.toggleInfo(_:)), "i"),
                item("Set as Desktop Picture", #selector(Viewer.setAsDesktopPicture(_:))),
                .separator(),
                item("Move to Trash", #selector(Viewer.deletePicture(_:)), key(NSBackspaceCharacter)),
                .separator(),
                item("Print…", #selector(Viewer.printPicture(_:)), "p"),
            ])
    }

    private static var edit: NSMenu {
        menu(
            "Edit",
            [
                item("Undo", Selector(("undo:")), "z"),
                item("Redo", Selector(("redo:")), "z", [.command, .shift]),
                .separator(),
                item("Copy", #selector(Viewer.copy(_:)), "c"),
                item("Copy Path", #selector(Viewer.copyPath(_:)), "c", [.command, .option]),
            ])
    }

    private static var view: NSMenu {
        menu(
            "View",
            [
                item("Best Fit", #selector(Viewer.zoomToFit(_:)), "9"),
                item("Actual Size", #selector(Viewer.zoomToActualSize(_:)), "0"),
                item("Zoom In", #selector(Viewer.zoomIn(_:)), "+"),
                item("Zoom Out", #selector(Viewer.zoomOut(_:)), "-"),
                .separator(),
                submenu("Sort By", sortMenu()),
                .separator(),
                item("Keep on Top", #selector(Viewer.toggleKeepOnTop(_:)), "t", [.command, .option]),
                item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            ])
    }

    static func sortMenu() -> NSMenu {
        let keys = SortKey.allCases.enumerated().map { item($1.title, #selector(Viewer.sortByKey(_:)), tag: $0) }
        let directions = [item("Ascending", #selector(Viewer.sortAscending(_:)), tag: 1), item("Descending", #selector(Viewer.sortAscending(_:)), tag: 0)]
        return menu("Sort By", keys + [.separator()] + directions)
    }

    private static var picture: NSMenu {
        menu(
            "Image",
            [
                item("Rotate Left", #selector(Viewer.rotateLeft(_:)), "l"),
                item("Rotate Right", #selector(Viewer.rotateRight(_:)), "r"),
            ])
    }

    /// Play has no shortcut here, because Space also presses buttons for people who use the keyboard only. `handleKey` takes it.
    private static var playback: NSMenu {
        menu(
            "Playback",
            [
                item("Play", #selector(Viewer.togglePlaying(_:))),
                item("Forward 5 Seconds", #selector(Viewer.skipForward(_:)), key(NSRightArrowFunctionKey), .option),
                item("Back 5 Seconds", #selector(Viewer.skipBack(_:)), key(NSLeftArrowFunctionKey), .option),
                .separator(),
                item("Increase Volume", #selector(Viewer.volumeUp(_:))),
                item("Decrease Volume", #selector(Viewer.volumeDown(_:))),
                item("Mute", #selector(Viewer.toggleMuted(_:))),
            ])
    }

    private static var go: NSMenu {
        menu(
            "Go",
            [
                item("Next", #selector(Viewer.goToNext(_:)), key(NSRightArrowFunctionKey), []),
                item("Previous", #selector(Viewer.goToPrevious(_:)), key(NSLeftArrowFunctionKey), []),
                item("First", #selector(Viewer.goToFirst(_:)), key(NSHomeFunctionKey), []),
                item("Last", #selector(Viewer.goToLast(_:)), key(NSEndFunctionKey), []),
                .separator(),
                item("Next Page", #selector(Viewer.goToNextPage(_:)), key(NSRightArrowFunctionKey), .option),
                item("Previous Page", #selector(Viewer.goToPreviousPage(_:)), key(NSLeftArrowFunctionKey), .option),
                .separator(),
                item("Slide Show", #selector(Viewer.startSlideshow(_:)), "f", [.command, .shift]),
            ])
    }

    private static var window: NSMenu {
        let menu = menu(
            "Window",
            [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                item("Zoom", #selector(NSWindow.performZoom(_:))),
                .separator(),
                item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
            ])
        NSApp.windowsMenu = menu
        return menu
    }

    private static var help: NSMenu {
        let menu = menu("Help", [item("Pixstep on GitHub", #selector(AppDelegate.showProjectPage(_:)))])
        NSApp.helpMenu = menu
        return menu
    }

    /// The right-click menu of a picture.
    static func contextMenu() -> NSMenu {
        menu(
            "",
            [
                submenu("Open With", OpenWithMenu.shared.menu),
                .separator(),
                item("Set as Desktop Picture", #selector(Viewer.setAsDesktopPicture(_:))),
                item("Reveal in Finder", #selector(Viewer.revealInFinder(_:))),
                .separator(),
                item("Rotate Right", #selector(Viewer.rotateRight(_:))),
                item("Rotate Left", #selector(Viewer.rotateLeft(_:))),
                .separator(),
                item("Copy", #selector(Viewer.copy(_:))),
                item("Move to Trash", #selector(Viewer.deletePicture(_:))),
                .separator(),
                submenu("Sort By", sortMenu()),
                item("Get Info", #selector(Viewer.toggleInfo(_:))),
            ])
    }
}

extension SortKey {
    var title: String {
        switch self {
        case .name: return "Name"
        case .dateModified: return "Date Modified"
        case .dateCreated: return "Date Created"
        case .dateTaken: return "Date Taken"
        case .size: return "Size"
        case .kind: return "Kind"
        }
    }
}

/// Lists recent files each time it opens.
@MainActor
final class RecentFilesMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Open Recent")

    override init() {
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(AppDelegate.openRecent(_:)), keyEquivalent: "")
            item.representedObject = url
            item.toolTip = url.path
            menu.addItem(item)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "").target =
            NSDocumentController.shared
    }
}

/// Lists the other apps that can open the current file.
@MainActor
final class OpenWithMenu: NSObject, NSMenuDelegate {
    static let shared = OpenWithMenu()
    let menu = NSMenu(title: "Open With")

    override init() {
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let url = (NSApp.delegate as? AppDelegate)?.frontViewer?.model.current?.url else {
            menu.addItem(withTitle: "No File", action: nil, keyEquivalent: "")
            return
        }
        let preferred = NSWorkspace.shared.urlForApplication(toOpen: url)
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url).filter { $0 != Bundle.main.bundleURL }
        func name(_ app: URL) -> String { FileManager.default.displayName(atPath: app.path) }
        for app in apps.sorted(by: { ($0 == preferred ? 0 : 1, name($0).lowercased()) < ($1 == preferred ? 0 : 1, name($1).lowercased()) }) {
            let item = NSMenuItem(title: name(app), action: #selector(ViewerWindowController.openWith(_:)), keyEquivalent: "")
            item.representedObject = app
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if apps.isEmpty { menu.addItem(withTitle: "No Other Apps", action: nil, keyEquivalent: "") }
    }
}
