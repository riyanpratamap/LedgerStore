import Foundation
import GRDB

enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        try db.execute(sql: """
            CREATE TABLE migration_flag (id INTEGER PRIMARY KEY, walletId INTEGER NOT NULL,
              storedValue TEXT NOT NULL, reason TEXT NOT NULL, action TEXT NOT NULL,
              category TEXT NOT NULL, note TEXT, occurredAt DATETIME NOT NULL);
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            if row["kind"] as String == "text" {
                try flag(id, "stored_as_text_nan", "quarantined")
                continue
            }
            let amount: Double = row["amount"]
            var cents = cents(amount, .plain)
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                switch policy {
                case .quarantine:
                    try flag(id, "typed_three_decimals", "quarantined")
                    continue
                case .roundHalfEven:
                    cents = Self.cents(amount, .bankers)
                    try flag(id, "typed_three_decimals", "kept, rounded half even to \(cents) cents")
                case .roundHalfAwayFromZero:
                    try flag(id, "typed_three_decimals", "kept, rounded half away from zero to \(cents) cents")
                }
            }
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents, id])
        }

        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    static func cents(_ amount: Double, _ mode: NSDecimalNumber.RoundingMode) -> Int64 {
        var value = Decimal(string: String(amount))! * 100
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, mode)
        return NSDecimalNumber(decimal: result).int64Value
    }
}
