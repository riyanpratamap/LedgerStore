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

    /* I'll make balance return an Int64, since the sum is now whole cents. */
    /// SUM(amountCents) for the wallet. Returns 0 for a wallet with no transactions.
    public func balance(for walletId: Int64) throws -> Int64 {
        try database.reader.read { db in
            /* I'll fetch an Int64 instead of a Double, to match the new return type. */
            try Int64.fetchOne(
                db,
                sql: """
                    /* I'll sum amountCents instead of amount, since that's the new column. */
                    SELECT COALESCE(SUM(amountCents), 0)
                    FROM "transaction"
                    WHERE walletId = ?
                    """,
                arguments: [walletId]
            ) ?? 0
        }
    }
}
