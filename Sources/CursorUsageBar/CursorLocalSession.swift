import Foundation
import SQLite3

/// Reads the Cursor desktop app's signed-in session and turns it into the
/// dashboard cookie the usage API expects: `<userId>%3A%3A<jwt>`.
enum CursorLocalSession {
    static func cookieValue() -> String? {
        guard let accessToken = readAccessToken(), !accessToken.isEmpty else { return nil }
        return SessionCookie.dashboardValue(from: accessToken)
    }

    private static func readAccessToken() -> String? {
        let path = NSHomeDirectory() + "/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        guard FileManager.default.fileExists(atPath: path) else { return nil }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        let uri = "file:\(path)?mode=ro"
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard let cString = sqlite3_column_text(statement, 0) else { return nil }
        let raw = String(cString: cString).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

enum SessionCookie {
    /// Normalizes a pasted cookie, a raw JWT, or a `user::jwt` value into the
    /// percent-encoded form the dashboard sends.
    static func dashboardValue(from raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "WorkosCursorSessionToken="
        if value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        guard !value.isEmpty else { return nil }

        var decoded = value
        while let next = decoded.removingPercentEncoding, next != decoded {
            decoded = next
        }

        if let separator = decoded.range(of: "::") {
            let userId = String(decoded[..<separator.lowerBound])
            let jwt = String(decoded[separator.upperBound...])
            guard !userId.isEmpty, jwt.contains(".") else { return nil }
            return encoded(userId: userId, jwt: jwt)
        }

        guard let userId = userId(fromJWT: decoded) else { return nil }
        return encoded(userId: userId, jwt: decoded)
    }

    private static func encoded(userId: String, jwt: String) -> String {
        let safeUserId = userId.replacingOccurrences(of: "|", with: "%7C")
        return "\(safeUserId)%3A%3A\(jwt)"
    }

    private static func userId(fromJWT jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder != 0 {
            payload += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = json["sub"] as? String,
              !sub.isEmpty else {
            return nil
        }
        return sub.split(separator: "|").last.map(String.init) ?? sub
    }
}
