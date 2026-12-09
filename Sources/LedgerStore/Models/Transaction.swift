import Foundation
import GRDB

/// A single ledger entry.
///
/// `amount` is stored as REAL. `category` is free text on purpose: users type
/// their own categories and we never normalised them (see CHANGELOG 1.0).
public struct Transaction: Codable, Equatable, Hashable, Sendable {
    public var id: Int64?
    public var walletId: Int64
    /* For the Transaction struct, I'll change amount property to amountCents as an Int64, since whole cents can't drift like a Double. */
    public var amountCents: Int64
    public var category: String
    public var note: String?
    public var occurredAt: Date

    /* In the initializer, I'll rename the parameter amount to amountCents, so it matches the property. */
    public init(
        id: Int64? = nil,
        walletId: Int64,
        amountCents: Int64,
        category: String,
        note: String? = nil,
        occurredAt: Date
    ) {
        self.id = id
        self.walletId = walletId
        /* Then in the initializer body, I'll assign amountCents, to match the new parameter. */
        self.amountCents = amountCents
        self.category = category
        self.note = note
        self.occurredAt = occurredAt
    }
}

extension Transaction: FetchableRecord, MutablePersistableRecord {
    // "transaction" is an SQL keyword. GRDB quotes it in the query interface;
    // any raw SQL must write it as "transaction" with double quotes.
    public static let databaseTableName = "transaction"

    public static let wallet = belongsTo(Wallet.self)

    public enum Columns {
        public static let id = Column(CodingKeys.id)
        public static let walletId = Column(CodingKeys.walletId)
        /* Further down, in Columns, I'll change the amount column to amountCents and point it to amountCents, 
        since the old amount column no longer exists. */
        public static let amountCents = Column(CodingKeys.amountCents)
        public static let category = Column(CodingKeys.category)
        public static let note = Column(CodingKeys.note)
        public static let occurredAt = Column(CodingKeys.occurredAt)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
