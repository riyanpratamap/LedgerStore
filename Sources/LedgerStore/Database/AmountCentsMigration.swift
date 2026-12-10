import GRDB

enum AmountCentsMigration {
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }
    /* On the empty line below the cents helper, I'll add the run function that DatabaseManager calls. It turns every Double into cents. */
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* As the first line inside run, I'll create an empty migration_flag table from transaction, so flagged rows stay safe. */
        try db.execute(sql: #"CREATE TABLE migration_flag AS SELECT id, walletId, amount AS storedValue, '' AS reason, '' AS action FROM "transaction" WHERE 0"#)
        
        /* Right below it, I'll add an amountCents column, so the indexes stay. */
        try db.execute(sql: #"ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER"#)

        /*
            STOP, Look at the doc!
        */

        /* Below the ALTER TABLE line, before the loop, I'll pick the rounding rule once, since the policy is the same for every row. Quarantine never rounds a flagged row, and clean rows are already whole cents, so away from zero is safe for it too. */
        let rule: FloatingPointRoundingRule = policy == .roundHalfEven ? .toNearestOrEven : .toNearestOrAwayFromZero
        
        /* Right below the rule, I'll read every row with its type, since 'nan' is stored as text. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        
        /* Below the rows query, I'll start a loop over every row. */
        for row in rows {
            /* At the top of the loop, I'll read the row's id, to update the right row later. */
            let id: Int64 = row["id"]
            
            /* Below it, I'll mark text rows, since 'nan' isn't money. */
            let isText = row["kind"] as String == "text"
            
            /* Then I'll read the amount, and use zero for text rows, so the math below doesn't fail. */
            let amount: Double = isText ? 0 : row["amount"]
            
            /* Still in the loop, I'll flag text rows and three-decimal rows, with a tolerance, so float noise doesn't count. */
            if isText || abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* Inside the if block, text rows are quarantined under every policy, since 'nan' has no amount to round. Three-decimal rows follow the policy. */
                let action = isText || policy == .quarantine ? "quarantined" : "kept"
            
                /* Below the action line, I'll log the row in migration_flag, with its reason, so support can find it. */
                try db.execute(sql: #"INSERT INTO migration_flag SELECT id, walletId, amount, ?, ? FROM "transaction" WHERE id = ?"#, arguments: [isText ? "text_nan" : "three_decimals", action, id])
            
                /* Then a quarantined row skips the rest of the loop, so it never gets cents. */
                if action == "quarantined" { continue }
            }
        
            /* After the if block, as the last line of the loop, I'll save the cents. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents(amount, rule), id])
        }

        /* After the loop, I'll remove rows with no cents, since those are the quarantined ones, now safe in migration_flag. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        
        /* Last, at the end of run, I'll drop the old amount column, so nothing reads the Double again. */
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }
}
