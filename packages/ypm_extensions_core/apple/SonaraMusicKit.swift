import Foundation
import MusicKit

/// Native hand-off for the reviewed Apple Music source. Callers supply no
/// Apple account identity, service URL, web cookies or private signing key.
@MainActor
enum SonaraMusicKit {
    static func authorize(_ arguments: Any?, reply: @escaping (Any?) -> Void) {
        guard let options = arguments as? [String: Any],
              let interactive = options["interactive"] as? Bool else {
            reply(["failure": "unsupported"])
            return
        }
        guard #available(iOS 15, macOS 12, *) else {
            reply(["failure": "unsupported"])
            return
        }
        let supplied = options["developerToken"] as? String
        Task { @MainActor in
            reply(await issue(interactive: interactive, developerToken: supplied))
        }
    }

    @available(iOS 15, macOS 12, *)
    private static func issue(interactive: Bool, developerToken: String?) async -> [String: String] {
        var status = MusicAuthorization.currentStatus
        if status == .notDetermined, interactive {
            status = await MusicAuthorization.request()
        }
        switch status {
        case .authorized: break
        case .restricted: return ["failure": "restricted"]
        case .denied: return ["failure": "permissionDenied"]
        case .notDetermined: return ["failure": "canceled"]
        @unknown default: return ["failure": "unsupported"]
        }
        do {
            let provider = MusicDataRequest.tokenProvider
            let options: MusicTokenRequestOptions = interactive ? [.ignoreCache] : []
            let developer: String
            if let developerToken, !developerToken.isEmpty {
                developer = developerToken
            } else {
                developer = try await provider.developerToken(options: options)
            }
            guard !developer.isEmpty else { return ["failure": "developerTokenRequestFailed"] }
            let user = try await provider.userToken(for: developer, options: options)
            guard !user.isEmpty, MusicAuthorization.currentStatus == .authorized else {
                return ["failure": "userTokenRequestFailed"]
            }
            return ["developerToken": developer, "userToken": user]
        } catch let error as MusicTokenRequestError {
            return ["failure": error.rawValue]
        } catch {
            // Provider errors can contain server details. Never return the raw error.
            return ["failure": "userTokenRequestFailed"]
        }
    }
}
