import Foundation

extension TranslationClient {
    /// Accept explicit origins and /v1 only. Rebuild from a restricted authority
    /// so Foundation and the HTTP stack never have to interpret ambiguous input.
    static func validatedLocalBaseURL(_ raw: String) throws -> URL {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count < 320, value.utf8.allSatisfy({ (33...126).contains($0) }),
              !value.contains("%"), !value.contains("\\"),
              let parts = URLComponents(string: value, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              ["", "/", "/v1", "/v1/"].contains(parts.path),
              let host = parts.host?.lowercased(), isPrivateHost(host),
              (1...65535).contains(parts.port ?? 1) else { throw TranslationError.invalidLocalURL }
        let origin = scheme + "://" + host + (parts.port.map { ":\($0)" } ?? "")
        guard value.lowercased() == origin + parts.path,
              let url = URL(string: origin + "/v1") else { throw TranslationError.invalidLocalURL }
        return url
    }

    private static func isPrivateHost(_ host: String) -> Bool {
        if host == "localhost" || host == "[::1]" { return true }
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        if host.hasSuffix(".local") && host.count <= 253 {
            return fields.allSatisfy { field in
                !field.isEmpty && field.count <= 63 && field.first != "-" && field.last != "-" &&
                    field.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }
        }
        guard fields.count == 4,
              fields.allSatisfy({ part in UInt8(part).map { String($0) == part } == true }),
              let first = UInt8(fields[0]), let second = UInt8(fields[1]) else { return false }
        return first == 127 || first == 10 || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168)
    }

    static func validatedLocalBaseURL(_ raw: String, apiKey: String) throws -> URL {
        let url = try validatedLocalBaseURL(raw)
        if url.scheme == "http" && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let host = url.host, host == "localhost" || host == "[::1]" || host == "::1"
                || (host.hasPrefix("127.") && !host.hasSuffix(".local")) else {
                throw TranslationError.insecureLocalKey
            }
        }
        return url
    }
}
