import Foundation
import GRDB

/// Owns the SQLite connection and the schema migrator.
public final class DatabaseManager: Sendable {
    public let writer: any DatabaseWriter

    /* First, I add a policy parameter to the file-based initializer, so the caller decides how contested rows are handled */
    /// Opens (or creates) the database file at `path` and migrates it.
    public convenience init(path: String, policy: ContestedRowPolicy = .quarantine) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        #if DEBUG
        config.publicStatementArguments = true
        #endif
        let pool = try DatabasePool(path: path, configuration: config)
        try self.init(writer: pool, policy: policy)
    }

    /* The writer initializer takes the same policy and passes it to the migrator. The tests use this one with an in-memory database */
    /// Wraps an existing writer. Used by tests with an in-memory `DatabaseQueue`.
    public init(writer: any DatabaseWriter, policy: ContestedRowPolicy = .quarantine) throws {
        self.writer = writer
        try Self.migrator(policy: policy).migrate(writer)
    }

    public var reader: any DatabaseReader { writer }

    /* The migrator takes the policy too. I keep eraseDatabaseOnSchemaChange off, because a shipped database must never be wiped */
    public static func migrator(policy: ContestedRowPolicy) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        #if DEBUG
        // Off on purpose: shipped DBs must never be wiped. Flip locally only.
        // migrator.eraseDatabaseOnSchemaChange = true
        #endif

        // v1-initial was amended in 1.1 (note) and 1.2 (indexes) before we had
        // a second migration. Do not edit it again: add a new migration instead.
        /* v1-initial stays exactly as it is, because it has been frozen since version 1.2.0 */
        migrator.registerMigration("v1-initial") { db in
            try db.create(table: "wallet") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "transaction") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("walletId", .integer)
                    .notNull()
                    .references("wallet", onDelete: .cascade)
                t.column("amount", .double).notNull()
                t.column("category", .text).notNull()
                t.column("note", .text)
                t.column("occurredAt", .datetime).notNull()
            }

            try db.create(
                index: "transaction_on_walletId",
                on: "transaction",
                columns: ["walletId"]
            )
            try db.create(
                index: "transaction_on_occurredAt",
                on: "transaction",
                columns: ["occurredAt"]
            )
        }

        /* Then I register the new v2-amount-cents migration. It runs AmountCentsMigration with the chosen policy */
        migrator.registerMigration("v2-amount-cents") { db in
            try AmountCentsMigration.run(db, policy: policy)
        }

        return migrator
    }
}