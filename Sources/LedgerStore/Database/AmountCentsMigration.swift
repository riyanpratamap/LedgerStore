/* At the top of the file, I'll import GRDB, since the migration runs its SQL through it. */
import GRDB

/* Below the import, I'll create the AmountCentsMigration enum with one run function, so all the conversion lives in one place. */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* Inside run, I'll create the migration_flag table, so flagged rows have a safe place to go. */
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
            /* Then I'll add amountCents as a new column, since rebuilding the table would mean recreating its indexes. */
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        /* Right below, I'll add a small flag helper that copies one row into migration_flag, since three places in the loop need it. */
        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            /* Inside the helper, I'll copy the row with its stored value as text, plus the reason and action, so support sees exactly what was there. */
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        /* Under the helper, I'll pick the rounding rule once, before the loop. 
        Only roundHalfEven rounds ties to even, so the other policies use normal rounding. */
        let rule: FloatingPointRoundingRule = policy == .roundHalfEven ? .toNearestOrEven : .toNearestOrAwayFromZero

        /* Next, I'll read every row with its storage type. 
        I need typeof, because the 'nan' rows are stored as text, and the Swift model would read them as zero. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* Inside the loop, I'll quarantine text rows first and skip them, since 'nan' is not a real amount. */
            if row["kind"] as String == "text" {
                try flag(id, "text_nan", "quarantined")
                continue
            }
            /* Then I'll check for a third decimal, with a tolerance of one thousandth of a cent. 
            An exact check would also catch about seven hundred rows of float noise. */
            let amount: Double = row["amount"]
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* For a three-decimal row, the quarantine policy moves it aside. 
                The rounding policies keep it, but I still log it as kept, so every contested row is traceable. */
                if policy == .quarantine {
                    try flag(id, "three_decimals", "quarantined")
                    continue
                }
                try flag(id, "three_decimals", "kept")
            }
            /* At the end of the loop, I'll write the cents for every row that stays, since that's its new value. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents(amount, rule), id])
        }

        /* After the loop, I'll delete the rows that got no cents, since they're safe in migration_flag. 
        Then I'll drop the old amount column, so nothing can read the Double again. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* At the bottom of the file, I'll add the cents helper. 
    It rounds at a thousandth of a dollar first, which clears float noise like 0.28999 for 0.29. 
    Then it rounds to whole cents with the policy's rule. */
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }
}
