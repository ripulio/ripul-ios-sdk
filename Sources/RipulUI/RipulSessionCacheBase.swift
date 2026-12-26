import Foundation

public protocol RipulSessionCache: AnyObject {
    func data(forKey key: String) -> Data?
    func stringArray(forKey key: String) -> [String]?
    func dictionary(forKey key: String) -> [String: Any]?
    func bool(forKey key: String) -> Bool
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)

    /// The backing store, for `@AppStorage(store:)` and any typed access the
    /// protocol does not enumerate.
    var userDefaults: UserDefaults { get }
}
