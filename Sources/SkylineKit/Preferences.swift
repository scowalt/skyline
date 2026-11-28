import Foundation

public struct Preferences: Sendable {
    private enum Key {
        static let usesDemoData = "usesDemoData"
        static let seededBundledServer = "seededBundledServer"
    }

    public init() {}

    public var usesDemoData: Bool {
        get { AppGroup.defaults.bool(forKey: Key.usesDemoData) }
        nonmutating set { AppGroup.defaults.set(newValue, forKey: Key.usesDemoData) }
    }

    public var seededBundledServer: Bool {
        get { AppGroup.defaults.bool(forKey: Key.seededBundledServer) }
        nonmutating set { AppGroup.defaults.set(newValue, forKey: Key.seededBundledServer) }
    }
}
