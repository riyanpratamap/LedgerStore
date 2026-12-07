/* I'll import Foundation and GRDB, since I need Decimal and the database tools. */
import Foundation
import GRDB

/* I'll create an AmountCentsMigration enum with a run function, to keep all the conversion in one place. */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* I'll create the migration_flag table and add an amountCents column, since flagged rows need a home and the indexes should stay untouched. */
        try db.execute(sql: """
            CREATE TABLE migration_flag (id INTEGER PRIMARY KEY, walletId INTEGER NOT NULL,
              storedValue TEXT NOT NULL, reason TEXT NOT NULL, action TEXT NOT NULL,
              category TEXT NOT NULL, note TEXT, occurredAt DATETIME NOT NULL);
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        /* I'll add a flag helper to copy one row into migration_flag, since several branches below need it. */
        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        /* I'll read every row with its storage type, since the 'nan' rows are stored as text and the model would read them as zero. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* I'll quarantine text rows right away, since 'nan' is not a real amount. */
            if row["kind"] as String == "text" {
                try flag(id, "stored_as_text_nan", "quarantined")
                continue
            }
            /* I'll convert real amounts to cents through Decimal, since a Double can carry tiny float noise. */
            let amount: Double = row["amount"]
            var cents = cents(amount, .plain)
            /* I'll check for a third decimal with a small tolerance, since float noise is not a real third decimal. */
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* I'll switch on the policy for contested rows, so quarantine can flag the row and skip it. */
                switch policy {
                case .quarantine:
                    try flag(id, "typed_three_decimals", "quarantined")
                    continue
                /* I'll round half-even for this policy and still flag the row, since every contested row must be logged. */
                case .roundHalfEven:
                    cents = Self.cents(amount, .bankers)
                    try flag(id, "typed_three_decimals", "kept, rounded half even to \(cents) cents")
                /* I'll keep the plain rounding for this policy and flag the row too, for the same reason. */
                case .roundHalfAwayFromZero:
                    try flag(id, "typed_three_decimals", "kept, rounded half away from zero to \(cents) cents")
                }
            }
            /* I'll write the cents back for every kept row, since that's its new value. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents, id])
        }

        /* I'll delete the rows with no cents and drop the old amount column, since quarantined rows now live in migration_flag and nothing should read the Double again. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* I'll create a cents helper that returns whole Int64 cents, since both rounding modes share it. */
    static func cents(_ amount: Double, _ mode: NSDecimalNumber.RoundingMode) -> Int64 {
        /* I'll go through text into Decimal before multiplying, since that keeps float noise out of the cents. */
        var value = Decimal(string: String(amount))! * 100
        /* I'll round to zero decimals and return an Int64, since the new column stores whole cents. */
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, mode)
        return NSDecimalNumber(decimal: result).int64Value
    }
}
