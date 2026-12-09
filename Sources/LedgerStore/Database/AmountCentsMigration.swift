/* At the top, I'll import GRDB, since the migration runs SQL. */
import GRDB

/* Below it, I'll add the run function that DatabaseManager calls. */
enum AmountCentsMigration {
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
        /* Inside run, I'll create an empty migration_flag table from transaction, so flagged rows stay safe. */
        try db.execute(sql: #"CREATE TABLE migration_flag AS SELECT id, walletId, amount AS storedValue, '' AS reason, '' AS action FROM "transaction" WHERE 0"#)
        /* Then I'll add an amountCents column, so the indexes stay. */
        try db.execute(sql: #"ALTER TABLE "transaction" ADD COLUMN amountCents INTEGER"#)

        /* Next, I'll pick the rounding rule once, before the loop. */
        let rule: FloatingPointRoundingRule = policy == .roundHalfEven ? .toNearestOrEven : .toNearestOrAwayFromZero

        /* I'll read every row with its type, since 'nan' is stored as text. */
        let rows = try Row.fetchAll(db, sql: #"SELECT id, amount, typeof(amount) AS kind FROM "transaction""#)
        for row in rows {
            let id: Int64 = row["id"]
            /* In the loop, I'll mark text rows, since 'nan' isn't money. */
            let isText = row["kind"] as String == "text"
            let amount: Double = isText ? 0 : row["amount"]
            /* Then I'll flag text rows and three-decimal rows, with a tolerance, so float noise doesn't count. */
            if isText || abs(amount * 100 - (amount * 100).rounded()) > 0.001 {
                /* Quarantine moves the row aside. The rounding policies keep it, but I'll still log it. */
                let action = isText || policy == .quarantine ? "quarantined" : "kept"
                try db.execute(
                    sql: #"INSERT INTO migration_flag SELECT id, walletId, amount, ?, ? FROM "transaction" WHERE id = ?"#, 
                    arguments: [isText ? "text_nan" : "three_decimals", action, id]
                )
                if action == "quarantined" { continue }
            }
            /* At the end of the loop, I'll save the cents. */
            try db.execute(sql: #"UPDATE "transaction" SET amountCents = ? WHERE id = ?"#, arguments: [cents(amount, rule), id])
        }

        /* After the loop, I'll remove rows with no cents, then drop the old column, so nothing reads the Double again. */
        try db.execute(sql: #"DELETE FROM "transaction" WHERE amountCents IS NULL"#)
        try db.alter(table: "transaction") { t in t.drop(column: "amount") }
    }

    /* At the bottom, I'll add the cents helper. It rounds at a tenth of a cent first, to clear float noise, then to whole cents. */
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }
}
