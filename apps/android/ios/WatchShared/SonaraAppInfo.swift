import Foundation

enum SonaraAppInfo {
    static let authors = "Sw1m813, Rhinemor & 9mb-Project"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
}
