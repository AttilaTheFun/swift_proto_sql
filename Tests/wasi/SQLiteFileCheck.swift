import CSQLite

// The SQLite an Isomer guest links (//swift_proto_sql:CSQLite), run under a
// WASI engine with a directory mapped in: a database in a file, written,
// closed and opened again, with full-text search (FTS5), a second connection
// beside the first, and the "unix-none" VFS (no lock files) by default.
// Each line prints "ok" or what differed.

func check(_ name: String, _ actual: String, _ expected: String) {
    print(actual == expected ? "ok   \(name)" : "FAIL \(name): got \(actual.debugDescription), want \(expected.debugDescription)")
}

final class Database {
    let handle: OpaquePointer

    init(_ path: String) {
        var db: OpaquePointer?
        let code = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard code == SQLITE_OK, let db else { fatalError("open \(path): \(code)") }
        handle = db
    }

    deinit { sqlite3_close(handle) }

    func run(_ sql: String) -> String {
        sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK ? "ok" : String(cString: sqlite3_errmsg(handle))
    }

    /// The first column of every row, joined by commas.
    func rows(_ sql: String) -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            return "prepare: " + String(cString: sqlite3_errmsg(handle))
        }
        defer { sqlite3_finalize(statement) }
        var out: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "NULL")
        }
        return out.joined(separator: ",")
    }
}

@main
struct SQLiteFileCheck {
    static func main() {
        let path = "/tmp/cache.sqlite"
        check("default VFS", sqlite3_vfs_find(nil).map { String(cString: $0.pointee.zName) } ?? "none", "unix-none")
        do {
            let db = Database(path)
            check("create", db.run("CREATE TABLE rows(id INTEGER PRIMARY KEY, session TEXT, body TEXT)"), "ok")
            check("fts5", db.run("CREATE VIRTUAL TABLE rows_fts USING fts5(body, content='rows', content_rowid='id')"), "ok")
            var inserts = "BEGIN;"
            for i in 1...150 {
                inserts += "INSERT INTO rows(session, body) VALUES('s\(i % 3)', 'row \(i) \(i == 42 ? "pagination cache" : "plain")');"
            }
            inserts += "INSERT INTO rows_fts(rows_fts) VALUES('rebuild');COMMIT;"
            check("insert in a transaction", db.run(inserts), "ok")
            check("match", db.rows("SELECT rowid FROM rows_fts WHERE rows_fts MATCH 'pagination'"), "42")
            // A page of 50 from the end, as a transcript reads backwards.
            check("page", db.rows("SELECT count(*) FROM (SELECT id FROM rows ORDER BY id DESC LIMIT 50 OFFSET 100)"), "50")
            let second = Database(path)
            check("second connection reads", second.rows("SELECT count(*) FROM rows"), "150")
            check("second connection writes", second.run("DELETE FROM rows WHERE session = 's0'"), "ok")
            check("first sees it", db.rows("SELECT count(*) FROM rows"), "100")
        }
        // Closed (both connections went out of scope): open the file again.
        let reopened = Database(path)
        check("persisted", reopened.rows("SELECT count(*) FROM rows"), "100")
        check("journal mode", reopened.rows("PRAGMA journal_mode"), "delete")
        check("integrity", reopened.rows("PRAGMA integrity_check"), "ok")
        print("ok")
    }
}
