import Foundation
import GRDB

/// Owns the SQLite connection and the schema migrator.
public final class DatabaseManager: Sendable {
    public let writer: any DatabaseWriter

    /* In the convenience initializer, I add a policy parameter of type ContestedRowPolicy. In Stage 3A I leave out the default. In Stage 3C, I come back and add equals quarantine. */
    /// Opens (or creates) the database file at `path` and migrates it.
    public convenience init(path: String, policy: ContestedRowPolicy = .quarantine) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        #if DEBUG
        config.publicStatementArguments = true
        #endif
        let pool = try DatabasePool(path: path, configuration: config)
        /* At the end, I pass the policy on to the writer initializer. */
        try self.init(writer: pool, policy: policy)
    }

    /* The writer initializer gets the same policy parameter, also without a default in Stage 3A. */
    /// Wraps an existing writer. Used by tests with an in-memory `DatabaseQueue`.
    public init(writer: any DatabaseWriter, policy: ContestedRowPolicy = .quarantine) throws {
        self.writer = writer
        /* Then I call migrator with the policy, and migrate the writer. */
        try Self.migrator(policy: policy).migrate(writer)
    }

    public var reader: any DatabaseReader { writer }

    /* The migrator becomes a static function that takes the policy, because the new migration needs it. */
    public static func migrator(policy: ContestedRowPolicy) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        #if DEBUG
        // Off on purpose: shipped DBs must never be wiped. Flip locally only.
        // migrator.eraseDatabaseOnSchemaChange = true
        #endif

        // v1-initial was amended in 1.1 (note) and 1.2 (indexes) before we had
        // a second migration. Do not edit it again: add a new migration instead.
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

        /* After the frozen v1-initial, I register a new migration called v2-amount-cents. Inside, it calls AmountCentsMigration run with the policy. */
        migrator.registerMigration("v2-amount-cents") { db in
            try AmountCentsMigration.run(db, policy: policy)
        }

        return migrator
    }
}
