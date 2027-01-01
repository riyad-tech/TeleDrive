import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteValue: Sendable {
    case integer(Int64)
    case real(Double)
    case text(String)
    case null
}

public struct SQLiteRow: Sendable {
    private let values: [String: SQLiteValue]

    init(values: [String: SQLiteValue]) {
        self.values = values
    }

    public func int64(_ column: String) -> Int64? {
        if case .integer(let v) = values[column] { return v }
        return nil
    }

    public func int(_ column: String) -> Int? {
        int64(column).map(Int.init)
    }

    public func bool(_ column: String) -> Bool {
        (int64(column) ?? 0) != 0
    }

    public func double(_ column: String) -> Double? {
        if case .real(let v) = values[column] { return v }
        if case .integer(let v) = values[column] { return Double(v) }
        return nil
    }

    public func string(_ column: String) -> String? {
        if case .text(let v) = values[column] { return v }
        return nil
    }
}

public struct SQLiteMigration: Sendable {
    public let version: Int
    public let name: String
    public let statements: [String]

    public init(version: Int, name: String, statements: [String]) {
        self.version = version
        self.name = name
        self.statements = statements
    }
}

/// Thread-safe native SQLite3 wrapper with WAL mode, parameterized queries, transactions, and versioned migrations.
public final class SQLiteDatabase: @unchecked Sendable {
    private let lock = NSLock()
    private var db: OpaquePointer?
    public let path: String

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed (\(result))"
            if let handle { sqlite3_close(handle) }
            throw TeleDriveError.databaseError(message)
        }
        self.db = handle

        try execute("PRAGMA foreign_keys = ON;")
        if path != ":memory:" {
            try execute("PRAGMA journal_mode = WAL;")
        }
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA busy_timeout = 5000;")
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    public func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        lock.lock()
        defer { lock.unlock() }
        try executeUnlocked(sql, bindings: bindings)
    }

    public func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        lock.lock()
        defer { lock.unlock() }
        return try queryUnlocked(sql, bindings: bindings)
    }

    @discardableResult
    public func inTransaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        try executeUnlocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try body()
            try executeUnlocked("COMMIT TRANSACTION;")
            return result
        } catch {
            try? executeUnlocked("ROLLBACK TRANSACTION;")
            throw error
        }
    }

    public func migrate(_ migrations: [SQLiteMigration]) throws {
        lock.lock()
        defer { lock.unlock() }

        try executeUnlocked("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                applied_at REAL NOT NULL
            );
            """)

        let appliedRows = try queryUnlocked("SELECT version FROM schema_migrations;")
        let appliedVersions = Set(appliedRows.compactMap { $0.int("version") })

        for migration in migrations.sorted(by: { $0.version < $1.version }) {
            guard !appliedVersions.contains(migration.version) else { continue }
            try executeUnlocked("BEGIN IMMEDIATE TRANSACTION;")
            do {
                for statement in migration.statements {
                    try executeUnlocked(statement)
                }
                try executeUnlocked(
                    "INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?);",
                    bindings: [.integer(Int64(migration.version)), .text(migration.name), .real(Date().timeIntervalSince1970)]
                )
                try executeUnlocked("COMMIT TRANSACTION;")
            } catch {
                try? executeUnlocked("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    public func currentSchemaVersion() throws -> Int {
        let rows = try query("SELECT MAX(version) AS max_version FROM schema_migrations;")
        return rows.first?.int("max_version") ?? 0
    }

    // MARK: - Internal Unlocked Helpers

    public func executeUnlocked(_ sql: String, bindings: [SQLiteValue] = []) throws {
        guard let db else { throw TeleDriveError.databaseError("Database is closed.") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TeleDriveError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        try bind(bindings, to: stmt)

        let stepResult = sqlite3_step(stmt)
        guard stepResult == SQLITE_DONE || stepResult == SQLITE_ROW else {
            throw TeleDriveError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
    }

    func queryUnlocked(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        guard let db else { throw TeleDriveError.databaseError("Database is closed.") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TeleDriveError.databaseError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        try bind(bindings, to: stmt)

        var rows: [SQLiteRow] = []
        let columnCount = sqlite3_column_count(stmt)
        while true {
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                for index in 0..<columnCount {
                    guard let nameCString = sqlite3_column_name(stmt, index) else { continue }
                    let name = String(cString: nameCString)
                    switch sqlite3_column_type(stmt, index) {
                    case SQLITE_INTEGER:
                        dict[name] = .integer(sqlite3_column_int64(stmt, index))
                    case SQLITE_FLOAT:
                        dict[name] = .real(sqlite3_column_double(stmt, index))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(stmt, index) {
                            dict[name] = .text(String(cString: ptr))
                        } else {
                            dict[name] = .text("")
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(SQLiteRow(values: dict))
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                throw TeleDriveError.databaseError(String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }

    private func bind(_ bindings: [SQLiteValue], to stmt: OpaquePointer) throws {
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .integer(let v):
                code = sqlite3_bind_int64(stmt, index, v)
            case .real(let v):
                code = sqlite3_bind_double(stmt, index, v)
            case .text(let v):
                code = sqlite3_bind_text(stmt, index, v, -1, sqliteTransient)
            case .null:
                code = sqlite3_bind_null(stmt, index)
            }
            guard code == SQLITE_OK else {
                let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Bind error \(code)"
                throw TeleDriveError.databaseError(message)
            }
        }
    }
}
