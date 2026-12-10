import GRDB

enum AmountCentsMigration {
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }
    /* On empty line 7, below the cents helper, I'll add the run function that DatabaseManager calls. */
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* On line 8, inside run, I'll create an empty migration_flag table from transaction, so flagged rows stay safe. */
        try db.execute(sql: #"CREATE TABLE migration_flag AS SELECT id, walletId, amount AS storedValue, '' AS reason, '' AS action FROM "transaction" WHERE 0"#)
        /* On line 9, I'll add an amountCents column, so the indexes stay. */
        try db.execute(sql: #"ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER"#)

        /*
            STOP, Look at the doc!
        */

        /* On line 10, I'll pick the rounding rule once, before the loop, since the policy is the same for every row. Quarantine never rounds a flagged row, and clean rows are already whole cents, so away from zero is safe for it too. */
        let rule: FloatingPointRoundingRule = policy == .roundHalfEven ? .toNearestOrEven : .toNearestOrAwayFromZero
        /* On line 11, I'll read every row with its type, since 'nan' is stored as text. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        /* On line 12, I'll start the loop. On lines 13 to 15, I'll read the id, mark text rows, and use zero as their amount, since 'nan' isn't money. */
        for row in rows {
            let id: Int64 = row["id"]
            let isText = row["kind"] as String == "text"
            let amount: Double = isText ? 0 : row["amount"]
            /* On line 16, I'll flag text rows and three-decimal rows, with a tolerance, so float noise doesn't count. */
            if isText || abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* On line 17, text rows are quarantined under every policy, since 'nan' has no amount to round. Three-decimal rows follow the policy. */
                let action = isText || policy == .quarantine ? "quarantined" : "kept"
                /* On line 18, I'll log the row in migration_flag. On line 19, a quarantined row skips the rest of the loop. */
                try db.execute(sql: #"INSERT INTO migration_flag SELECT id, walletId, amount, ?, ? FROM "transaction" WHERE id = ?"#, arguments: [isText ? "text_nan" : "three_decimals", action, id])
                if action == "quarantined" { continue }
            }
            /* On line 21, below the if block, I'll save the cents. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents(amount, rule), id])
        }
        /* On lines 23 and 24, after the loop, I'll remove rows with no cents, then drop the old column, so nothing reads the Double again. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }
}
