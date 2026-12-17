// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android v1.1.13:
//   base/pass/src/main/kotlin/app/myspoti/pass/PassServer.kt (PassServer & PassClient wire framing)
//
// Wire-compatible HTTP/1.1 framing:
//   Request:
//     POST /pass HTTP/1.1\r\n
//     Host: <host>:<port>\r\n
//     Content-Type: application/octet-stream\r\n
//     Content-Length: <n>\r\n
//     Connection: close\r\n\r\n
//     <b64url(senderKey)>.<b64url(nonce)>.<b64url(box)>
//   Response:
//     HTTP/1.1 <code> <OK|Error>\r\n
//     Content-Type: text/plain\r\n
//     Content-Length: <n>\r\n
//     Connection: close\r\n\r\n
//     <text>

import Foundation

/// Errors thrown while encoding or decoding `:pass` wire envelopes.
public enum PassWireError: Error, Equatable, Sendable {
    case invalidEnvelopeFormat
    case invalidBase64Part
}

/// Result of incrementally parsing an incoming HTTP/1.1 `:pass` request buffer.
public enum PassHTTPRequestParseResult: Equatable, Sendable {
    case incomplete
    case ready(body: Data)
    case rejected(statusCode: Int, message: String)
}

/// Wire-compatible HTTP/1.1 and sealed-envelope framing for Android <-> iOS `:pass` transfers.
public enum PassWireFraming {
    /// Maximum accepted HTTP body size (48 MB, matching Android `PassServer.MAX_BODY`).
    public static let maxBodyBytes = 48 * 1024 * 1024
    /// Maximum accepted HTTP header block size (16 KB) to defend against header floods.
    public static let maxHeaderBytes = 16 * 1024

    private static let headerTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n

    /// Encodes a `PassSealedEnvelope` as `<b64url(senderKey)>.<b64url(nonce)>.<b64url(box)>` UTF-8 bytes.
    public static func encodeEnvelope(_ sealed: PassSealedEnvelope) -> Data {
        let text = "\(PassBase64URL.encode(sealed.senderKey)).\(PassBase64URL.encode(sealed.nonce)).\(PassBase64URL.encode(sealed.box))"
        return Data(text.utf8)
    }

    /// Decodes `<b64url(senderKey)>.<b64url(nonce)>.<b64url(box)>` UTF-8 bytes into a `PassSealedEnvelope`.
    public static func decodeEnvelope(_ data: Data) throws -> PassSealedEnvelope {
        guard let text = String(data: data, encoding: .utf8) else {
            throw PassWireError.invalidEnvelopeFormat
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else {
            throw PassWireError.invalidEnvelopeFormat
        }
        guard let senderKey = PassBase64URL.decode(String(parts[0])),
              let nonce = PassBase64URL.decode(String(parts[1])),
              let box = PassBase64URL.decode(String(parts[2])) else {
            throw PassWireError.invalidBase64Part
        }
        return PassSealedEnvelope(senderKey: senderKey, nonce: nonce, box: box)
    }

    /// Builds a complete HTTP/1.1 `POST /pass` request matching Android `PassClient.send`.
    public static func buildHTTPPostRequest(host: String, port: Int, body: Data) -> Data {
        let head =
            "POST /pass HTTP/1.1\r\n" +
            "Host: \(host):\(port)\r\n" +
            "Content-Type: application/octet-stream\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }

    /// Parses an incoming HTTP/1.1 request buffer incrementally.
    public static func parseHTTPRequest(
        _ buffer: Data,
        maxBodyBytes: Int = PassWireFraming.maxBodyBytes
    ) -> PassHTTPRequestParseResult {
        guard let headerEndRange = buffer.range(of: headerTerminator) else {
            if buffer.count > maxHeaderBytes {
                return .rejected(statusCode: 431, message: "headers too large")
            }
            return .incomplete
        }

        let headerData = buffer[buffer.startIndex..<headerEndRange.lowerBound]
        guard headerData.count <= maxHeaderBytes,
              let headerText = String(data: headerData, encoding: .utf8) else {
            return .rejected(statusCode: 400, message: "bad request")
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .rejected(statusCode: 400, message: "bad request")
        }

        guard requestLine.hasPrefix("POST /pass ") else {
            return .rejected(statusCode: 404, message: "not here")
        }

        var contentLength: Int?
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length" {
                contentLength = Int(value)
            }
        }

        guard let length = contentLength, length >= 1, length <= maxBodyBytes else {
            return .rejected(statusCode: 413, message: "too large")
        }

        let bodyStart = headerEndRange.upperBound
        let availableBody = buffer.distance(from: bodyStart, to: buffer.endIndex)
        if availableBody < length {
            return .incomplete
        }

        let bodyEnd = buffer.index(bodyStart, offsetBy: length)
        return .ready(body: Data(buffer[bodyStart..<bodyEnd]))
    }

    /// Builds an HTTP/1.1 plain-text response matching Android `PassServer.handle`.
    public static func buildHTTPResponse(statusCode: Int, message: String) -> Data {
        let reason = statusCode == 200 ? "OK" : "Error"
        let body = Data(message.utf8)
        let head =
            "HTTP/1.1 \(statusCode) \(reason)\r\n" +
            "Content-Type: text/plain\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }

    /// Extracts the HTTP status code from the first line of a response (e.g. `HTTP/1.1 200 OK` -> `200`).
    public static func parseHTTPResponseStatusCode(_ data: Data) -> Int? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let firstLine: String
        if let crlf = text.range(of: "\r\n") {
            firstLine = String(text[..<crlf.lowerBound])
        } else if let lf = text.firstIndex(of: "\n") {
            firstLine = String(text[..<lf])
        } else {
            firstLine = text
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }
}
