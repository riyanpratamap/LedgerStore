/* I'll import GRDB, since I need the database tools. */
import GRDB

/* I'll create an AmountCentsMigration enum with a run function, to keep all the conversion in one place. */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* I'll create the migration_flag table and add an amountCents column, since flagged rows need a home and the indexes should stay untouched. */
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
            ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER;
            """)

        /* I'll add a flag helper to copy one row into migration_flag, since several places below need it. */
        func flag(_ id: Int64, _ reason: String, _ action: String) throws {
            try db.execute(sql: """
                INSERT INTO migration_flag SELECT id, walletId, CAST(amount AS TEXT), ?, ?,
                  category, note, occurredAt FROM "transaction" WHERE id = ?
                """, arguments: [reason, action, id])
        }

        /* I'll pick the rounding rule once, since only roundHalfEven differs from normal rounding. */
        let rule: FloatingPointRoundingRule = policy == .roundHalfEven ? .toNearestOrEven : .toNearestOrAwayFromZero

        /* I'll read every row with its storage type, since the 'nan' rows are stored as text and the model would read them as zero. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* I'll quarantine text rows right away, since 'nan' is not a real amount. */
            if row["kind"] as String == "text" {
                try flag(id, "text_nan", "quarantined")
                continue
            }
            /* I'll check for a third decimal with a small tolerance, since float noise is not a real third decimal. */
            let amount: Double = row["amount"]
            if abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* I'll quarantine the row for the quarantine policy, and log it as kept for the rounding policies, since every contested row must be logged. */
                if policy == .quarantine {
                    try flag(id, "three_decimals", "quarantined")
                    continue
                }
                try flag(id, "three_decimals", "kept")
            }
            /* I'll write the cents back for every kept row, since that's its new value. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents(amount, rule), id])
        }

        /* I'll delete the rows with no cents and drop the old amount column, since quarantined rows now live in migration_flag and nothing should read the Double again. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* I'll create a cents helper that multiplies by a thousand first, since that clears the float noise before the final rounding. */
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }
}
