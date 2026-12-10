import Foundation
import GRDB

public struct TransactionRepository: Sendable {
    private let database: DatabaseManager

    public init(database: DatabaseManager) {
        self.database = database
    }

    @discardableResult
    public func insert(_ transaction: Transaction) throws -> Transaction {
        try database.writer.write { db in
            try transaction.inserted(db)
        }
    }

    /// Newest first, matching the wallet detail screen.
    public func fetch(walletId: Int64) throws -> [Transaction] {
        try database.reader.read { db in
            try Transaction
                .filter(Transaction.Columns.walletId == walletId)
                .order(Transaction.Columns.occurredAt.desc, Transaction.Columns.id.desc)
                .fetchAll(db)
        }
    }

    /* In the balance function at the bottom, at the end of its first line, I'll change Double to Int64, since a sum of whole cents is a whole number. */
    /// SUM(amountCents) for the wallet. Returns 0 for a wallet with no transactions.
    public func balance(for walletId: Int64) throws -> Int64 {
        try database.reader.read { db in
            /* Inside it, on the fetchOne line, I'll change Double to Int64 again, to match the return type. */
            try Int64.fetchOne(
                db,
                sql: """
                    /* In the SQL below, I'll change amount to amountCents, since the amount column is dropped. */
                    SELECT COALESCE(SUM(amountCents), 0)
                    FROM "transaction"
                    WHERE walletId = ?
                    """,
                arguments: [walletId]
            ) ?? 0
        }
    }
}
