// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import Foundation

/// Single write-time redaction gateway for all diagnostic log lines and exported text.
///
/// Strips or masks:
/// - Cookies and `Cookie` / `Set-Cookie` headers
/// - Bearer / Basic / SAPISIDHASH / OAuth tokens, JWTs, and token/secret/API-key pairs
/// - `Authorization` / `Proxy-Authorization` and auth-token headers
/// - Passwords and URL userinfo (`user:pass@host`)
/// - Account e-mail addresses
/// - Full URLs with query strings or fragments (retaining host and path only)
public enum LogRedactor {
    /// Default single-line length limit applied by `redact(_:)`.
    public static let defaultMaxLineLength: Int = 1024

    private struct ReplacementRule {
        let regex: NSRegularExpression
        let template: String
    }

    // Precompiled static regular expressions (thread-safe for concurrent matching per Apple docs).
    private static let urlRegex: NSRegularExpression = makeRegex(#"(?:https?|wss?)://[^\s"'<>)\]]+"#)

    private static let headerRules: [ReplacementRule] = [
        ReplacementRule(
            regex: makeRegex(#"(?i)\b(proxy-authorization|authorization)\s*:\s*[^;\r\n]+"#),
            template: "$1: [REDACTED]"
        ),
        ReplacementRule(
            regex: makeRegex(#"(?i)\b(set-cookie|cookie)\s*:\s*[^\r\n]+"#),
            template: "$1: [REDACTED]"
        ),
        ReplacementRule(
            regex: makeRegex(#"(?i)\b(x-auth-token|x-access-token|x-csrf-token|x-api-key|client-token)\s*[:=]\s*(?!\[REDACTED\])("[^"]*"|'[^']*'|[^\s,&;}\]]+)"#),
            template: "$1=[REDACTED]"
        ),
    ]

    private static let postURLRules: [ReplacementRule] = [
        // Bare relative paths carrying query strings (e.g. `/login?code=abc`).
        ReplacementRule(
            regex: makeRegex(#"(?<![A-Za-z0-9._-])(/[A-Za-z0-9._~/%-]*)\?[^\s"'<>)\]]+"#),
            template: "$1"
        ),
        // Auth scheme tokens (Bearer, Basic, SAPISIDHASH, OAuth).
        ReplacementRule(
            regex: makeRegex(#"(?i)\b(Bearer|Basic|SAPISIDHASH|OAuth)\s+[A-Za-z0-9._~+/=-]{4,}"#),
            template: "$1 [REDACTED]"
        ),
        // Compact JWS / JWT tokens.
        ReplacementRule(
            regex: makeRegex(#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}\b"#),
            template: "[REDACTED_JWT]"
        ),
        // JSON string fields holding secrets, tokens, cookies, provider session cookies, passwords, or email addresses.
        ReplacementRule(
            regex: makeRegex(#"(?i)"(sp_dc|sp_key|sp_t|sp_landing|sapisid|hsid|ssid|apisid|sid|__secure-3papisid|__secure-1papisid|__secure-3psid|__secure-1psid|login_info|jsessionid|phpsessid|sessionid|session_id|csrftoken|x-auth-token|x-access-token|x-csrf-token|x-api-key|client-token|password|passwd|pwd|passphrase|secret|client_secret|access_token|refresh_token|id_token|auth_token|oauth_token|oauth_token_secret|code_verifier|token|api_key|apikey|cookie|cookies|authorization|proxy-authorization|session_token|csrf_token|private_key|email|e-mail|user_email|account_email)"\s*:\s*"(?:\\.|[^"\\])*""#),
            template: #""$1":"[REDACTED]""#
        ),
        // Key=value / key:value pairs for cookies, passwords, tokens, and authorization values.
        // Negative lookahead skips values already replaced with `[REDACTED]` (keeps redaction idempotent).
        ReplacementRule(
            regex: makeRegex(#"(?i)\b(sp_dc|sp_key|sp_t|sp_landing|sapisid|hsid|ssid|apisid|sid|__secure-3papisid|__secure-1papisid|__secure-3psid|__secure-1psid|login_info|jsessionid|phpsessid|sessionid|session_id|csrftoken|password|passwd|pwd|passphrase|secret|client_secret|access_token|refresh_token|id_token|auth_token|oauth_token|oauth_token_secret|code_verifier|token|api_key|apikey|session_token|csrf_token|private_key|authorization|proxy-authorization|cookie|cookies)\s*[:=]\s*(?!\[REDACTED\])("[^"]*"|'[^']*'|[^\s,&;}\]]+)"#),
            template: "$1=[REDACTED]"
        ),
        // Email addresses anywhere in free text.
        ReplacementRule(
            regex: makeRegex(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
            template: "[REDACTED_EMAIL]"
        ),
    ]

    /// Runs a single log line or state field through all redaction rules, normalizes
    /// line breaks to spaces, and caps length to `maxLength`.
    public static func redact(_ input: String, maxLength: Int = defaultMaxLineLength) -> String {
        let singleLine = input
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let sanitized = applyRedactionRules(to: singleLine)
        guard maxLength > 0, sanitized.count > maxLength else {
            return sanitized
        }
        if maxLength == 1 {
            return "…"
        }
        return String(sanitized.prefix(maxLength - 1)) + "…"
    }

    /// Runs a multi-line payload (such as a MetricKit JSON document) through the exact same
    /// redaction rules while preserving line breaks and document structure.
    public static func redactDocument(_ input: String) -> String {
        let lines = input.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" })
        return lines.map { applyRedactionRules(to: String($0)) }.joined(separator: "\n")
    }

    /// Formats a URL as host and path only (never scheme credentials, query string, or fragment),
    /// then passes the result through `redact(_:)`.
    public static func safeURLSummary(_ url: URL?) -> String {
        guard let url else { return "none" }
        if url.isFileURL {
            let name = url.lastPathComponent.isEmpty ? "file" : url.lastPathComponent
            return redact("file:///\(name)")
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let host = components.host, !host.isEmpty {
            let path = components.path.isEmpty ? "/" : components.path
            return redact("\(host)\(path)")
        }
        return redact(sanitizeMatchedURL(url.absoluteString))
    }

    // MARK: - Internal pipeline

    private static func applyRedactionRules(to input: String) -> String {
        guard !input.isEmpty else { return input }
        var result = applyRules(headerRules, to: input)
        result = redactURLs(in: result)
        result = applyRules(postURLRules, to: result)
        return result
    }

    private static func applyRules(_ rules: [ReplacementRule], to input: String) -> String {
        var current = input
        for rule in rules {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            current = rule.regex.stringByReplacingMatches(
                in: current,
                options: [],
                range: range,
                withTemplate: rule.template
            )
        }
        return current
    }

    private static func redactURLs(in input: String) -> String {
        let fullRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = urlRegex.matches(in: input, options: [], range: fullRange)
        guard !matches.isEmpty else { return input }

        var output = input
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let rawURL = String(output[range])
            let replacement = sanitizeMatchedURL(rawURL)
            output.replaceSubrange(range, with: replacement)
        }
        return output
    }

    private static func sanitizeMatchedURL(_ rawURL: String) -> String {
        var candidate = rawURL
        var trailingPunctuation = ""
        if !candidate.contains("?") && !candidate.contains("#") {
            while let last = candidate.last, last == "." || last == "," || last == ";" {
                trailingPunctuation.insert(last, at: trailingPunctuation.startIndex)
                candidate.removeLast()
            }
        }

        if let components = URLComponents(string: candidate),
           let host = components.host, !host.isEmpty {
            let path = components.path
            return host + path + trailingPunctuation
        }

        // Malformed URL fallback: strip scheme, query/fragment, and any userinfo before the first slash.
        var fallback = candidate
        if let schemeRange = fallback.range(of: "://") {
            fallback = String(fallback[schemeRange.upperBound...])
        }
        if let queryIndex = fallback.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            fallback = String(fallback[..<queryIndex])
        }
        let slashIndex = fallback.firstIndex(of: "/") ?? fallback.endIndex
        let authority = fallback[..<slashIndex]
        let pathPart = fallback[slashIndex...]
        let cleanAuthority: Substring
        if let atIndex = authority.lastIndex(of: "@") {
            cleanAuthority = authority[authority.index(after: atIndex)...]
        } else {
            cleanAuthority = authority
        }
        // Strip optional `:port` from fallback authority for consistency with URLComponents.host.
        let hostOnly: Substring
        if let colonIndex = cleanAuthority.lastIndex(of: ":"), !cleanAuthority.contains("]") {
            hostOnly = cleanAuthority[..<colonIndex]
        } else {
            hostOnly = cleanAuthority
        }
        guard !hostOnly.isEmpty else {
            return "[REDACTED_URL]" + trailingPunctuation
        }
        return String(hostOnly) + String(pathPart) + trailingPunctuation
    }

    private static func makeRegex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: [])
        } catch {
            preconditionFailure("Invalid static LogRedactor regex: \(pattern) (\(error))")
        }
    }
}
