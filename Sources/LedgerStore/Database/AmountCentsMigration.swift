import Foundation
import GRDB

/* Now I'm creating AmountCentsMigration.swift in the Database folder. This is where every Double amount becomes whole Int64 cents */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* First, I create migration_flag to keep every flagged row with its raw value and the reason. Then I add an amountCents column to the existing table, so the indexes and the foreign key stay untouched */
        try db.execute(sql: """
            CREATE TABLE migration_flag (id INTEGER PRIMARY KEY, walletId INTEGER NOT NULL,
              storedValue TEXT NOT NULL, reason TEXT NOT NULL, action TEXT NOT NULL,
              category TEXT NOT NULL, note TEXT, occurredAt DATETIME NOT NULL);
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        /* This flag helper copies one row into migration_flag with a single INSERT SELECT, so the category, note and date are kept too */
        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        /* Next, I read every row with typeof(amount), because the 'nan' rows are stored as text and the Swift model would quietly read them as zero */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* Text rows come from the 'nan' bug, so I quarantine them right away */
            if row["kind"] as String == "text" {
                try flag(id, "stored_as_text_nan", "quarantined")
                continue
            }
            /* For real numbers, I convert to cents first. A tolerance of one thousandth of a cent tells float noise apart from a real third decimal */
            let amount: Double = row["amount"]
            var cents = cents(amount, .plain)
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* Only the six contested rows reach this switch. Quarantine keeps them out of the ledger. The two rounding options keep them, and log the rounding */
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
            /* Every row that is kept gets its cents written back */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents, id])
        }

        /* Last, I remove the quarantined rows, which still have no cents. Then I drop the old amount column, so nothing can read the Double again */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* This helper reads the Double as text into a Decimal before rounding, so binary float noise can't push a value to the wrong cent */
    static func cents(_ amount: Double, _ mode: NSDecimalNumber.RoundingMode) -> Int64 {
        var value = Decimal(string: String(amount))! * 100
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, mode)
        return NSDecimalNumber(decimal: result).int64Value
    }
}
