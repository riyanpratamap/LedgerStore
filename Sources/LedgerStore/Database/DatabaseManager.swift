import Foundation
import GRDB

/// Owns the SQLite connection and the schema migrator.
public final class DatabaseManager: Sendable {
    public let writer: any DatabaseWriter

    /* In the first initializer, after path String, I'll add a policy parameter, so the caller decides how contested rows are handled. The default comes later, in Stage 3C, after the comparison. */
    /// Opens (or creates) the database file at `path` and migrates it.
    public convenience init(path: String, policy: ContestedRowPolicy = .quarantine) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        #if DEBUG
        config.publicStatementArguments = true
        #endif
        let pool = try DatabasePool(path: path, configuration: config)
        /* At the end of the same initializer, after writer pool, I'll pass the policy on, since the writer initializer runs the migrations. */
        try self.init(writer: pool, policy: policy)
    }

    /* In the second initializer, after DatabaseWriter, I'll add the same policy parameter, since the tests open in-memory databases through it. */
    /// Wraps an existing writer. Used by tests with an in-memory `DatabaseQueue`.
    public init(writer: any DatabaseWriter, policy: ContestedRowPolicy = .quarantine) throws {
        self.writer = writer
        /* Inside the second initializer, on the migrator line, I'll pass the policy, instead of using the old static property. */
        try Self.migrator(policy: policy).migrate(writer)
    }

    public var reader: any DatabaseReader { writer }

    /* Below the initializers, I'll turn the migrator into a function that takes the policy, since a static property can't take a parameter. */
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

        /* At the end of the migrator, right after the v1-initial block, I'll register v2-amount-cents. I can't edit v1-initial, because it already ran on users' devices. */
        migrator.registerMigration("v2-amount-cents") { db in
            try AmountCentsMigration.run(db, policy: policy)
        }

        return migrator
    }
}
