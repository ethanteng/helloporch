import Foundation

/// What a call screen says once its call is connected, with how long it has been on: "Video call · 4:12".
public enum ConnectedCall: String {
    case video = "Video call", voice = "Voice call", phone = "Phone call"

    /// "Video call · 4:12" in `language`, or "Video call connected" until Porch knows when the call was answered.
    public func status(seconds: TimeInterval?, in language: BedsideLanguage) -> String {
        guard let seconds else { return language.text("\(rawValue) connected") }
        return language.format("\(rawValue) · %@", arguments: [BedsideCall.duration(seconds)])
    }
}
