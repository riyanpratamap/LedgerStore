/* I start with import Foundation and import GRDB, because I need Decimal and the database tools. */
import Foundation
import GRDB

/* Then an enum called AmountCentsMigration, with one static run function. It takes the database and the policy. */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* First, one execute call with a multi-line SQL string. It creates the migration_flag table, with the row ID, the wallet, the stored value, the reason, the action, and the original category, note, and date. In the same string, I add an amountCents column to the transaction table. */
        try db.execute(sql: """
            CREATE TABLE migration_flag (id INTEGER PRIMARY KEY, walletId INTEGER NOT NULL,
              storedValue TEXT NOT NULL, reason TEXT NOT NULL, action TEXT NOT NULL,
              category TEXT NOT NULL, note TEXT, occurredAt DATETIME NOT NULL);
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        /* Next, a small helper called flag. It takes an ID, a reason, and an action. It copies that row into migration_flag with one INSERT SELECT, and keeps the amount as text. */
        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        /* Now I fetch every row with its id, its amount, and typeof amount, which I call kind. Then I loop over the rows and read the id. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* If the kind is text, the row is a 'nan' value. I flag it as stored_as_text_nan, quarantined, and skip to the next row. */
            if row["kind"] as String == "text" {
                try flag(id, "stored_as_text_nan", "quarantined")
                continue
            }
            /* For a real row, I read the amount as a Double, and convert it to cents with my cents helper, using plain rounding. */
            let amount: Double = row["amount"]
            var cents = cents(amount, .plain)
            /* Then I check for a third decimal. If amount times one hundred is more than one thousandth away from a whole number, the row is contested. */
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* For a contested row, I switch on the policy. Quarantine flags the row and skips it. */
                switch policy {
                case .quarantine:
                    try flag(id, "typed_three_decimals", "quarantined")
                    continue
                /* roundHalfEven rounds again with bankers rounding, and flags the row as kept, with the new cents. */
                case .roundHalfEven:
                    cents = Self.cents(amount, .bankers)
                    try flag(id, "typed_three_decimals", "kept, rounded half even to \(cents) cents")
                /* roundHalfAwayFromZero keeps the plain rounding, and flags the row as kept too. */
                case .roundHalfAwayFromZero:
                    try flag(id, "typed_three_decimals", "kept, rounded half away from zero to \(cents) cents")
                }
            }
            /* After the checks, I write the cents back with an UPDATE for this row ID. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents, id])
        }

        /* After the loop, I delete every row that still has no cents. Those are the quarantined rows. Then I drop the old amount column. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* Last, the cents helper. It takes a Double and a rounding mode, and returns Int64 cents. */
    static func cents(_ amount: Double, _ mode: NSDecimalNumber.RoundingMode) -> Int64 {
        /* I turn the Double into text and then into a Decimal, and multiply by one hundred. This way binary float noise can't move a cent. */
        var value = Decimal(string: String(amount))! * 100
        /* Then I round to zero decimal places with NSDecimalRound, and return the result as an Int64. */
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, mode)
        return NSDecimalNumber(decimal: result).int64Value
    }
}
