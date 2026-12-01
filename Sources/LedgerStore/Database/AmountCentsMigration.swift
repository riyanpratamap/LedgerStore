import Foundation
import GRDB

enum AmountCentsMigration {
    /*
        In the open AmountCentsMigration.swift editor pane,
        First I'll set a 0.001-cent tolerance so binary float noise doesn't get mistaken for three-decimal entries
    */
    static let contestedTolerance = 0.001

    /*
        Now I'm creating migration_flag to track flagged rows and transaction_new using integer amountCents
    */
    static func run(_ db: Database, policy: ContestedRowPolicy) throws {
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

        /*
            Next I'll query typeof(amount) directly in SQL so 'nan' text strings don't silently decode as zero
        */
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, walletId, amount, typeof(amount) AS kind,
                   category, note, occurredAt
            FROM "transaction"
            ORDER BY id
            """)

        /*
            I'll add a small insert helper to write clean or rounded rows into transaction_new as Int64 cents
        */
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

        /*
            Now I'll add a matching flag helper to log any quarantined or adjusted rows into migration_flag
        */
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

        /*
            In this loop I'll quarantine text 'nan' rows first, then migrate clean rows directly into transaction_new
        */
        for row in rows {
            let kind: String = row["kind"]
            if kind == "text" {
                let stored: String = row["amount"]
                try flag(row, stored: stored, reason: "stored_as_text_nan", action: "quarantined")
                continue
            }

            let amount: Double = row["amount"]
            let contested = abs(amount * 100 - (amount * 100).rounded()) > contestedTolerance
            if !contested {
                try insert(row, cents: cents(amount, .plain))
                continue
            }

            /*
                For the six contested three-decimal rows, I'll apply whichever ContestedRowPolicy was passed in
            */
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

        /*
            Once all rows are processed, I'll swap transaction_new into place and rebuild both version one indexes
        */
        try db.execute(sql: """
            DROP TABLE "transaction";
            ALTER TABLE transaction_new RENAME TO "transaction";
            CREATE INDEX transaction_on_walletId ON "transaction"(walletId);
            CREATE INDEX transaction_on_occurredAt ON "transaction"(occurredAt);
            """)
    }

    /*
        Finally, I'll convert Doubles through Decimal string parsing so binary float drift never skews rounding
    */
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
