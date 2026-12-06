import Foundation
import GRDB

enum AmountCentsMigration {
    /* First, I set a tolerance of one thousandth of a cent. Float noise stays below it, but a real third decimal goes above it */
    static let contestedTolerance = 0.001

    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* Now I create two tables. migration_flag keeps every flagged row, and transaction_new stores amounts as whole Int64 cents */
        try db.execute(sql: """
            CREATE TABLE migration_flag (
              id INTEGER PRIMARY KEY,
              walletId INTEGER NOT NULL,
              storedValue TEXT NOT NULL,
              reason TEXT NOT NULL,
              action TEXT NOT NULL,
              category TEXT NOT NULL,
              note TEXT,
              occurredAt DATETIME NOT NULL
            );
            CREATE TABLE transaction_new (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              walletId INTEGER NOT NULL REFERENCES wallet(id) ON DELETE CASCADE,
              amountCents INTEGER NOT NULL,
              category TEXT NOT NULL,
              note TEXT,
              occurredAt DATETIME NOT NULL
            );
            """)

        /* Next, I read every row with typeof(amount) in SQL. That way, the 'nan' text rows can't quietly turn into zero */
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, walletId, amount, typeof(amount) AS kind,
                   category, note, occurredAt
            FROM "transaction"
            ORDER BY id
            """)

        /* This small helper writes a clean or rounded row into transaction_new, in cents */
        func insert(_ row: Row, cents: Int64) throws {
            try db.execute(sql: """
                INSERT INTO transaction_new
                  (id, walletId, amountCents, category, note, occurredAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """, arguments: [
                    row["id"] as Int64,
                    row["walletId"] as Int64,
                    cents,
                    row["category"] as DatabaseValue,
                    row["note"] as DatabaseValue,
                    row["occurredAt"] as DatabaseValue,
                ])
        }

        /* And this matching helper logs a flagged row into migration_flag, with its raw stored value and the reason */
        func flag(_ row: Row, stored: String, reason: String, action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag
                  (id, walletId, storedValue, reason, action, category, note, occurredAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    row["id"] as Int64,
                    row["walletId"] as Int64,
                    stored,
                    reason,
                    action,
                    row["category"] as DatabaseValue,
                    row["note"] as DatabaseValue,
                    row["occurredAt"] as DatabaseValue,
                ])
        }

        /* Now I loop over every row. Text rows come from the 'nan' bug, so I quarantine them first */
        for row in rows {
            let kind: String = row["kind"]
            if kind == "text" {
                let stored: String = row["amount"]
                try flag(row, stored: stored, reason: "stored_as_text_nan", action: "quarantined")
                continue
            }

            /* For real numbers, I check if the amount is a clean two-decimal value. Clean rows go straight into transaction_new */
            let amount: Double = row["amount"]
            let contested = abs(amount * 100 - (amount * 100).rounded()) > contestedTolerance
            if !contested {
                try insert(row, cents: cents(amount, .plain))
                continue
            }

            /* The six contested rows follow the chosen policy. Quarantine keeps them out of the ledger. The two rounding options keep them, and log the rounding */
            switch policy {
            case .quarantine:
                try flag(row, stored: String(amount), reason: "typed_three_decimals",
                         action: "quarantined")
            case .roundHalfEven:
                let c = cents(amount, .bankers)
                try insert(row, cents: c)
                try flag(row, stored: String(amount), reason: "typed_three_decimals",
                         action: "kept, rounded half even to \(c) cents")
            case .roundHalfAwayFromZero:
                let c = cents(amount, .plain)
                try insert(row, cents: c)
                try flag(row, stored: String(amount), reason: "typed_three_decimals",
                         action: "kept, rounded half away from zero to \(c) cents")
            }
        }

        /* Once every row is handled, I swap transaction_new into place, and rebuild both indexes from version one */
        try db.execute(sql: """
            DROP TABLE "transaction";
            ALTER TABLE transaction_new RENAME TO "transaction";
            CREATE INDEX transaction_on_walletId ON "transaction"(walletId);
            CREATE INDEX transaction_on_occurredAt ON "transaction"(occurredAt);
            """)
    }

    /* Last, this helper turns a Double into cents through Decimal. Reading the number as text first stops float noise from changing the rounding */
    static func cents(_ amount: Double, _ mode: NSDecimalNumber.RoundingMode) -> Int64 {
        guard var value = Decimal(string: String(amount), locale: Locale(identifier: "en_US_POSIX")) else {
            preconditionFailure("AmountCentsMigration: cannot read \(amount) as a decimal")
        }
        value *= 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, mode)
        return NSDecimalNumber(decimal: rounded).int64Value
    }
}
