import Foundation

/// The update settings in Info.plist, checked without loading Sparkle.
enum UpdateFeed {
    /// Sparkle starts only when the bundle carries the release's public EdDSA
    /// key, names an https feed and requires signed feeds and archives.
    static func configured(_ info: [String: Any]) -> Bool {
        let key = (info["SUPublicEDKey"] as? String).flatMap { Data(base64Encoded: $0) }
        let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
        return key?.count == 32 && feed?.scheme == "https" && feed?.host?.isEmpty == false
            && info["SURequireSignedFeed"] as? Bool == true
            && info["SUVerifyUpdateBeforeExtraction"] as? Bool == true
    }
}
