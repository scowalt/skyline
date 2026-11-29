import Foundation

public struct Preferences: Sendable {
    private enum Key {
        static let usesDemoData = "usesDemoData"
        static let disconnectedFromServer = "disconnectedFromServer"
    }

    public init() {}

    public var usesDemoData: Bool {
        get { AppGroup.defaults.bool(forKey: Key.usesDemoData) }
        nonmutating set { AppGroup.defaults.set(newValue, forKey: Key.usesDemoData) }
    }

    public var disconnectedFromServer: Bool {
        get { AppGroup.defaults.bool(forKey: Key.disconnectedFromServer) }
        nonmutating set { AppGroup.defaults.set(newValue, forKey: Key.disconnectedFromServer) }
    }
}
