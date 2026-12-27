import AppKit
import ViewerCore

/// The user's settings. Also bound to controls in `SettingsView` by key.
enum Preferences {
    enum Key {
        static let wraps = "wrapAround"
        static let reusesWindow = "reuseWindow"
        static let quitsWithLastWindow = "quitWithLastWindow"
        static let background = "background"
        static let animates = "animateZoom"
        static let actualSize = "actualSizeUnit"
        static let wheel = "mouseWheel"
        static let rotation = "rotationPolicy"
        static let confirmsDelete = "confirmDelete"
        static let speed = "slideshowSpeed"
        static let shuffle = "slideshowShuffle"
        static let loop = "slideshowLoop"
        static let transition = "slideshowTransition"
        static let windowFrame = "viewerWindowFrame"
        static let playsVideos = "playVideos"
        static let volume = "videoVolume"
        static let muted = "videoMuted"
        static let showsHDR = "showHDR"
    }

    enum Background: String, CaseIterable {
        case automatic, white, gray, black

        var title: String {
            switch self {
            case .automatic: return "Match light or dark mode"
            case .white: return "White"
            case .gray: return "Gray"
            case .black: return "Black"
            }
        }

        var color: NSColor {
            switch self {
            case .automatic:
                return NSColor(name: nil) { appearance in
                    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                        ? NSColor(srgbRed: 0.12, green: 0.125, blue: 0.135, alpha: 1) : NSColor(srgbRed: 0.933, green: 0.953, blue: 0.98, alpha: 1)
                }
            case .white: return .white
            case .gray: return NSColor(white: 0.5, alpha: 1)
            case .black: return .black
            }
        }
    }

    enum ActualSizeUnit: String { case screenPixel, point }
    enum WheelAction: String { case zoom, browse }
    enum RotationPolicy: String { case ask, save, viewOnly }

    enum Transition: String, CaseIterable {
        case fade, slide, drift, none

        var title: String {
            switch self {
            case .fade: return "Fade"
            case .slide: return "Slide"
            case .drift: return "Slow zoom"
            case .none: return "None"
            }
        }
    }

    /// Tests replace this, so that they never touch the user's settings.
    static var defaults = UserDefaults.standard { didSet { registerDefaults() } }

    static func registerDefaults() {
        defaults.register(defaults: [
            Key.wraps: true, Key.reusesWindow: false, Key.quitsWithLastWindow: true, Key.background: Background.automatic.rawValue, Key.animates: true,
            Key.actualSize: ActualSizeUnit.screenPixel.rawValue, Key.wheel: WheelAction.zoom.rawValue, Key.rotation: RotationPolicy.ask.rawValue,
            Key.confirmsDelete: true, Key.speed: SlideshowSpeed.medium.rawValue, Key.shuffle: false, Key.loop: true, Key.transition: Transition.fade.rawValue,
            Key.playsVideos: true, Key.volume: 1.0, Key.muted: false, Key.showsHDR: true,
        ])
    }

    static var sorting: SortMemory { SortMemory(defaults: defaults) }

    static var wraps: Bool { defaults.bool(forKey: Key.wraps) }
    static var reusesWindow: Bool { defaults.bool(forKey: Key.reusesWindow) }
    static var quitsWithLastWindow: Bool { defaults.bool(forKey: Key.quitsWithLastWindow) }
    static var background: Background { value(Key.background) ?? .automatic }
    static var actualSizeUnit: ActualSizeUnit { value(Key.actualSize) ?? .screenPixel }
    static var wheelAction: WheelAction { value(Key.wheel) ?? .zoom }
    static var animates: Bool { defaults.bool(forKey: Key.animates) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static var rotationPolicy: RotationPolicy {
        get { value(Key.rotation) ?? .ask }
        set { defaults.set(newValue.rawValue, forKey: Key.rotation) }
    }
    static var confirmsDelete: Bool {
        get { defaults.bool(forKey: Key.confirmsDelete) }
        set { defaults.set(newValue, forKey: Key.confirmsDelete) }
    }
    static var slideshowSpeed: SlideshowSpeed {
        get { value(Key.speed) ?? .medium }
        set { defaults.set(newValue.rawValue, forKey: Key.speed) }
    }
    static var slideshowShuffles: Bool {
        get { defaults.bool(forKey: Key.shuffle) }
        set { defaults.set(newValue, forKey: Key.shuffle) }
    }
    static var slideshowLoops: Bool {
        get { defaults.bool(forKey: Key.loop) }
        set { defaults.set(newValue, forKey: Key.loop) }
    }
    static var slideshowTransition: Transition {
        get { value(Key.transition) ?? .fade }
        set { defaults.set(newValue.rawValue, forKey: Key.transition) }
    }
    static var showsHDR: Bool { defaults.bool(forKey: Key.showsHDR) }
    static var playsVideos: Bool { defaults.bool(forKey: Key.playsVideos) }
    static var volume: Double {
        get { min(max(defaults.object(forKey: Key.volume) as? Double ?? 1, 0), 1) }
        set { defaults.set(newValue, forKey: Key.volume) }
    }
    static var isMuted: Bool {
        get { defaults.bool(forKey: Key.muted) }
        set { defaults.set(newValue, forKey: Key.muted) }
    }
    static var windowFrame: NSRect? {
        get { defaults.string(forKey: Key.windowFrame).map(NSRectFromString).flatMap { $0.width > 0 ? $0 : nil } }
        set { defaults.set(newValue.map(NSStringFromRect), forKey: Key.windowFrame) }
    }

    private static func value<T: RawRepresentable>(_ key: String) -> T? where T.RawValue == String { defaults.string(forKey: key).flatMap(T.init) }
}
