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

public struct DatabaseHealthReport: Equatable, Sendable {
    public let isHealthy: Bool
    public let integrityMessages: [String]
    public let foreignKeyViolationCount: Int
    public let schemaVersion: Int

    public init(isHealthy: Bool, integrityMessages: [String], foreignKeyViolationCount: Int, schemaVersion: Int) {
        self.isHealthy = isHealthy
        self.integrityMessages = integrityMessages
        self.foreignKeyViolationCount = foreignKeyViolationCount
        self.schemaVersion = schemaVersion
    }
}

public struct WALCheckpointResult: Equatable, Sendable {
    public let busy: Int
    public let logFrames: Int
    public let checkpointedFrames: Int

    public init(busy: Int, logFrames: Int, checkpointedFrames: Int) {
        self.busy = busy
        self.logFrames = logFrames
        self.checkpointedFrames = checkpointedFrames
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
            let dbURL = URL(fileURLWithPath: path)
            try FileSecurityGuard.assertNotSymbolicLink(at: dbURL)
            let parent = dbURL.deletingLastPathComponent()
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
            enforceDatabaseFilePermissions()
        }
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA busy_timeout = 5000;")
    }

    public func enforceDatabaseFilePermissions() {
        guard path != ":memory:" else { return }
        FileSecurityGuard.enforceOwnerOnlyPermissions(at: URL(fileURLWithPath: path), isDirectory: false)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                FileSecurityGuard.enforceOwnerOnlyPermissions(at: sidecar, isDirectory: false)
            }
        }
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

    /// Runs `PRAGMA integrity_check` and `PRAGMA foreign_key_check` to verify database health.
    public func checkHealth() throws -> DatabaseHealthReport {
        lock.lock()
        defer { lock.unlock() }

        let integrityRows = try queryUnlocked("PRAGMA integrity_check;")
        let messages = integrityRows.compactMap { row -> String? in
            row.string("integrity_check")
        }
        let fkRows = try queryUnlocked("PRAGMA foreign_key_check;")
        let versionRows = (try? queryUnlocked("SELECT MAX(version) AS max_version FROM schema_migrations;")) ?? []
        let version = versionRows.first?.int("max_version") ?? 0
        let integrityOK = messages.count == 1 && messages.first?.lowercased() == "ok"
        let isHealthy = integrityOK && fkRows.isEmpty

        return DatabaseHealthReport(
            isHealthy: isHealthy,
            integrityMessages: messages,
            foreignKeyViolationCount: fkRows.count,
            schemaVersion: version
        )
    }

    /// Checkpoints the SQLite WAL file back into the main database.
    @discardableResult
    public func checkpointWAL(truncate: Bool = false) throws -> WALCheckpointResult {
        lock.lock()
        defer { lock.unlock() }

        guard path != ":memory:" else {
            return WALCheckpointResult(busy: 0, logFrames: 0, checkpointedFrames: 0)
        }
        let mode = truncate ? "TRUNCATE" : "PASSIVE"
        let rows = try queryUnlocked("PRAGMA wal_checkpoint(\(mode));")
        guard let row = rows.first else {
            enforceDatabaseFilePermissions()
            return WALCheckpointResult(busy: 0, logFrames: 0, checkpointedFrames: 0)
        }
        enforceDatabaseFilePermissions()
        return WALCheckpointResult(
            busy: row.int("busy") ?? 0,
            logFrames: row.int("log") ?? 0,
            checkpointedFrames: row.int("checkpointed") ?? 0
        )
    }

    public func optimize() throws {
        try execute("PRAGMA optimize;")
    }

    /// Performs a consistent online backup using SQLite's native C `sqlite3_backup` API (WAL-safe).
    public func backup(to destinationPath: String) throws {
        lock.lock()
        defer { lock.unlock() }

        guard let sourceDB = db else {
            throw TeleDriveError.databaseError("Source database is closed.")
        }

        let parent = URL(fileURLWithPath: destinationPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var destDB: OpaquePointer?
        let openResult = sqlite3_open_v2(
            destinationPath,
            &destDB,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openResult == SQLITE_OK, let destHandle = destDB else {
            let msg = destDB.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed (\(openResult))"
            if let destDB { sqlite3_close(destDB) }
            throw TeleDriveError.databaseError(msg)
        }
        defer { sqlite3_close(destHandle) }

        guard let backupHandle = sqlite3_backup_init(destHandle, "main", sourceDB, "main") else {
            throw TeleDriveError.databaseError(String(cString: sqlite3_errmsg(destHandle)))
        }
        defer { sqlite3_backup_finish(backupHandle) }

        while true {
            let step = sqlite3_backup_step(backupHandle, 64)
            if step == SQLITE_DONE {
                break
            } else if step == SQLITE_OK || step == SQLITE_BUSY || step == SQLITE_LOCKED {
                if step == SQLITE_BUSY || step == SQLITE_LOCKED {
                    usleep(10_000)
                }
                continue
            } else {
                throw TeleDriveError.databaseError("SQLite backup failed with code \(step).")
            }
        }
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

        var attempts = 0
        while true {
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_DONE || stepResult == SQLITE_ROW {
                return
            }
            if (stepResult == SQLITE_BUSY || stepResult == SQLITE_LOCKED) && attempts < 5 {
                attempts += 1
                sqlite3_reset(stmt)
                usleep(UInt32(attempts * 15_000))
                continue
            }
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
