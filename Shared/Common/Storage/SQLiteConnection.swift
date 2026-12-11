import Foundation
import SQLite3

public enum SQLiteError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case backupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): return "SQLite step failed: \(msg)"
        case .backupFailed(let msg): return "SQLite backup failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

public struct SQLiteRow: Sendable {
    private let values: [String: SQLiteValue]

    init(values: [String: SQLiteValue]) {
        self.values = values
    }

    public func int(_ key: String, default fallback: Int64 = 0) -> Int64 {
        switch values[key] {
        case .int(let v): return v
        case .double(let d): return Int64(d)
        case .text(let s): return Int64(s) ?? fallback
        default: return fallback
        }
    }

    public func bool(_ key: String, default fallback: Bool = false) -> Bool {
        int(key, default: fallback ? 1 : 0) != 0
    }

    public func double(_ key: String) -> Double? {
        switch values[key] {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public func string(_ key: String, default fallback: String = "") -> String {
        switch values[key] {
        case .text(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        default: return fallback
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe native SQLite3 wrapper supporting WAL mode and online backups.
public final class SQLiteConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.throne.sqlite.queue")
    private var db: OpaquePointer?
    public let path: String

    public init(path: String) throws {
        self.path = path
        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let h = handle { sqlite3_close(h) }
            throw SQLiteError.openFailed(msg)
        }
        self.db = opened
        sqlite3_busy_timeout(opened, 5000)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA foreign_keys=ON;")
        try execute("PRAGMA synchronous=NORMAL;")
    }

    deinit {
        close()
    }

    public func close() {
        queue.sync {
            if let handle = db {
                sqlite3_close_v2(handle)
                db = nil
            }
        }
    }

    public func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        try queue.sync {
            try executeUnlocked(sql, bindings: bindings)
        }
    }

    public func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        try queue.sync {
            try queryUnlocked(sql, bindings: bindings)
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try queue.sync {
            try executeUnlocked("BEGIN IMMEDIATE;")
            do {
                let result = try body()
                try executeUnlocked("COMMIT;")
                return result
            } catch {
                try? executeUnlocked("ROLLBACK;")
                throw error
            }
        }
    }

    /// Executes inside an existing transaction queue context.
    func executeUnlocked(_ sql: String, bindings: [SQLiteValue] = []) throws {
        guard let db else { throw SQLiteError.openFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw SQLiteError.prepareFailed("\(String(cString: sqlite3_errmsg(db))) [SQL: \(sql)]")
        }
        defer { sqlite3_finalize(statement) }
        bind(statement: statement, values: bindings)
        let rc = sqlite3_step(statement)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw SQLiteError.stepFailed("\(String(cString: sqlite3_errmsg(db))) [code \(rc)]")
        }
    }

    func queryUnlocked(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        guard let db else { throw SQLiteError.openFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw SQLiteError.prepareFailed("\(String(cString: sqlite3_errmsg(db))) [SQL: \(sql)]")
        }
        defer { sqlite3_finalize(statement) }
        bind(statement: statement, values: bindings)

        let colCount = sqlite3_column_count(statement)
        var rows: [SQLiteRow] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                for idx in 0..<colCount {
                    guard let namePtr = sqlite3_column_name(statement, idx) else { continue }
                    let name = String(cString: namePtr)
                    switch sqlite3_column_type(statement, idx) {
                    case SQLITE_NULL:
                        dict[name] = .null
                    case SQLITE_INTEGER:
                        dict[name] = .int(sqlite3_column_int64(statement, idx))
                    case SQLITE_FLOAT:
                        dict[name] = .double(sqlite3_column_double(statement, idx))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(statement, idx) {
                            dict[name] = .text(String(cString: ptr))
                        } else {
                            dict[name] = .text("")
                        }
                    case SQLITE_BLOB:
                        let len = Int(sqlite3_column_bytes(statement, idx))
                        if let ptr = sqlite3_column_blob(statement, idx), len > 0 {
                            dict[name] = .blob(Data(bytes: ptr, count: len))
                        } else {
                            dict[name] = .blob(Data())
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(SQLiteRow(values: dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }

    /// Creates a consistent single-file SQLite snapshot at `destinationURL` using sqlite3_backup API.
    public func backupTo(url destinationURL: URL) throws {
        try queue.sync {
            guard let src = db else { throw SQLiteError.openFailed("Database closed") }
            try? FileManager.default.removeItem(at: destinationURL)
            var dst: OpaquePointer?
            let rc = sqlite3_open_v2(destinationURL.path, &dst, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
            guard rc == SQLITE_OK, let dstHandle = dst else {
                if let h = dst { sqlite3_close(h) }
                throw SQLiteError.backupFailed("Cannot open destination DB")
            }
            defer { sqlite3_close(dstHandle) }
            guard let backup = sqlite3_backup_init(dstHandle, "main", src, "main") else {
                throw SQLiteError.backupFailed(String(cString: sqlite3_errmsg(dstHandle)))
            }
            let stepRC = sqlite3_backup_step(backup, -1)
            let finishRC = sqlite3_backup_finish(backup)
            if stepRC != SQLITE_DONE || finishRC != SQLITE_OK {
                throw SQLiteError.backupFailed("step=\(stepRC), finish=\(finishRC)")
            }
        }
    }

    private func bind(statement: OpaquePointer, values: [SQLiteValue]) {
        for (idx, val) in values.enumerated() {
            let pos = Int32(idx + 1)
            switch val {
            case .null:
                sqlite3_bind_null(statement, pos)
            case .int(let v):
                sqlite3_bind_int64(statement, pos, v)
            case .double(let d):
                sqlite3_bind_double(statement, pos, d)
            case .text(let s):
                sqlite3_bind_text(statement, pos, s, -1, SQLITE_TRANSIENT)
            case .blob(let data):
                _ = data.withUnsafeBytes { raw in
                    sqlite3_bind_blob(statement, pos, raw.baseAddress, Int32(data.count), SQLITE_TRANSIENT)
                }
            }
        }
    }
}
