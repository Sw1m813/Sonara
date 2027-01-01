// SPDX-License-Identifier: GPL-3.0-or-later
// Compile with ConnectProtocol.swift and ConnectTransport.swift on macOS.
// In-memory HTTP metadata and a two-frame fixture. No sockets or playback.
import Foundation
import CryptoKit

@main
struct RelayTests {
    static func main() async throws {
        let plugin = ConnectTrack(info: ["isLocal": false, "sourceId": "fixture"],
                                  route: ["streamPath": "/stream/relay"], sessionID: UUID())!
        let local = ConnectTrack(info: ["isLocal": true], route: ["streamPath": "/stream/song"],
                                 sessionID: UUID())!
        var pcm = Data("RIFF".utf8) + Data([44, 0, 0, 0]) + Data("WAVEfmt ".utf8)
        pcm += Data([16, 0, 0, 0, 1, 0, 2, 0, 128, 187, 0, 0, 0, 238, 2, 0, 4, 0, 16, 0])
        pcm += Data("data".utf8) + Data([8, 0, 0, 0, 1, 0, 2, 0, 3, 0, 4, 0])

        func response(_ code: Int = 200, length: Int? = 52, mime: String = "audio/wav",
                      range: String? = nil, relayError: String? = nil) -> HTTPURLResponse {
            var headers = ["Content-Type": mime]
            headers["Content-Length"] = length.map(String.init)
            headers["Content-Range"] = range
            headers["X-Sonara-Relay-Error"] = relayError
            return HTTPURLResponse(url: URL(string: "https://127.0.0.1/stream/test")!,
                                   statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        }

        func deleted(_ writer: RelayWriter) async throws {
            let url = writer.progress.url
            for _ in 0..<100 where FileManager.default.fileExists(atPath: url.path) {
                try await Task.sleep(for: .milliseconds(5))
            }
            precondition(!FileManager.default.fileExists(atPath: url.path))
        }

        let original = ConnectTrack(info: ["sourceId":"fixture"], l3: ["streamPath":"/stream/sample"],
                                    direct: nil, sessionID: UUID(), rawPush: true)!
        let digest = SHA256.hash(data: pcm).map { String(format: "%02x", $0) }.joined()
        for scenario in ["valid", "truncated", "offset", "hash", "limit", "type"] {
            let writer = RelayWriter(original)
            if scenario == "limit" {
                precondition(!writer.beginOriginal(size: RelayWriter.limit + 1, mime: "audio/mpeg"))
            } else if scenario == "type" {
                precondition(!writer.beginOriginal(size: pcm.count, mime: "text/html"))
            } else {
                precondition(writer.beginOriginal(size: pcm.count, mime: "audio/wav"))
                precondition(writer.append(pcm.prefix(10), offset: 0))
                if scenario != "truncated" {
                    let ok = writer.append(pcm.dropFirst(10), offset: scenario == "offset" ? 11 : 10)
                    precondition(ok == (scenario != "offset"))
                }
                writer.finish(nil, sha256: scenario == "hash" ? "00" : digest)
            }
            precondition(writer.progress.complete == (scenario == "valid"))
            precondition(writer.progress.pcmChannels == nil)
            if scenario == "valid" {
                let bytes = try Data(contentsOf: writer.progress.url)
                precondition(bytes == pcm)
            } else { precondition(writer.progress.failure != nil) }
            writer.cancel()
            try await deleted(writer)
        }

        for (reason, hint) in ["source": "地址", "file": "文件", "unsupported": "直连地址",
                               "container": "格式检查", "decoder": "解码", "pcm": "PCM",
                               "secret.invalid": "音源"] {
            let writer = RelayWriter(plugin)
            precondition(!writer.begin(response(415, length: 0, relayError: reason)))
            writer.finish(URLError(.cancelled))
            let message = writer.progress.failure?.localizedDescription ?? ""
            precondition(message.contains(hint) && !message.contains("secret.invalid"))
            try await deleted(writer)
        }

        // A 44-byte header and split stereo frames can cross any number of
        // network callbacks. Only bytes already visible to a reader count.
        for (track, http) in [(plugin, response(length: nil)),
                              (local, response(206, range: "bytes 0-51/52"))] {
            let writer = RelayWriter(track)
            precondition(writer.begin(http))
            for i in pcm.indices {
                precondition(writer.append(pcm[i...i]))
                let state = writer.progress
                precondition(!state.complete && state.failure == nil)
                precondition(state.pcmChannels == (i >= 43 ? 2 : nil))
                precondition(state.totalFrames == (i >= 43 ? 2 : 0))
                precondition(state.availableFrames == max(0, i + 1 - 44) / 4)
                precondition((0...1).contains(state.fraction))
                if i == 49 {
                    let visible = try Data(contentsOf: state.url)
                    precondition(visible.prefix(48) == pcm.prefix(48))
                }
            }
            writer.finish(nil)
            let end = writer.progress
            precondition(end.complete && end.fraction == 1 && end.availableFrames == 2)
            let saved = try Data(contentsOf: end.url)
            precondition(saved == pcm)
            writer.cancel()
            try await deleted(writer)
        }

        var mono = pcm
        mono[22] = 1
        mono.replaceSubrange(28..<34, with: [0, 119, 1, 0, 2, 0])
        let one = RelayWriter(plugin)
        precondition(one.begin(response()) && one.append(mono))
        one.finish(nil)
        precondition(one.progress.complete && one.progress.pcmChannels == 1 && one.progress.totalFrames == 4)
        one.cancel()
        try await deleted(one)

        // Local compressed files stay opaque until the transfer is complete.
        let opaque = RelayWriter(local)
        precondition(opaque.begin(response(mime: "audio/mpeg")))
        precondition(opaque.append(Data(repeating: 1, count: 52)))
        precondition(!opaque.progress.complete && opaque.progress.pcmChannels == nil)
        opaque.finish(nil)
        precondition(opaque.progress.complete && opaque.progress.url.pathExtension == "mp3")
        opaque.cancel()
        try await deleted(opaque)

        for invalid in [response(401), response(302), response(504), response(length: 0),
                        response(length: RelayWriter.limit + 1), response(mime: "audio/mpeg"),
                        response(206), response(206, range: "bytes 0-51/53"),
                        response(206, range: "bytes 1-52/53"), response(206, range: "bytes 0-52/53")] {
            let writer = RelayWriter(plugin)
            precondition(!writer.begin(invalid) && writer.progress.failure != nil)
            try await deleted(writer)
        }

        for count in [0, 1, 43, 44, 48, 51] {
            let writer = RelayWriter(plugin)
            precondition(writer.begin(response(length: nil)))
            precondition(writer.append(pcm.prefix(count)))
            writer.finish(nil)
            precondition(!writer.progress.complete && writer.progress.failure != nil)
            try await deleted(writer)
        }
        for (length, invalid) in [(51, pcm), (52, pcm + Data([0])), (52, Data(repeating: 0, count: 52))] {
            let writer = RelayWriter(plugin)
            precondition(writer.begin(response(length: length)))
            precondition(!writer.append(invalid))
            writer.finish(URLError(.cancelled))
            precondition(writer.progress.failure is ConnectFailure)
            try await deleted(writer)
        }

        let timeout = RelayWriter(plugin)
        precondition(timeout.begin(response()) && timeout.append(pcm.prefix(48)))
        timeout.finish(URLError(.timedOut))
        precondition((timeout.progress.failure as? URLError)?.code == .timedOut)
        try await deleted(timeout)

        let cancelled = RelayWriter(plugin)
        precondition(cancelled.begin(response()) && cancelled.append(pcm.prefix(48)))
        cancelled.cancel()
        precondition(!cancelled.append(pcm.suffix(4)))
        cancelled.finish(nil)
        precondition(cancelled.progress.failure is CancellationError && !cancelled.progress.complete)
        try await deleted(cancelled)
        print("Relay disk, frame boundaries, cancellation and validation passed")
    }
}
