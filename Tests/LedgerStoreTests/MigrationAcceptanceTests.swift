import Foundation
import GRDB
import XCTest
@testable import LedgerStore

/*
	Now I'll define the final acceptance test suite to generate Output/ledger_v2.sqlite with the default initializer and verify every invariant
*/
final class MigrationAcceptanceTests: XCTestCase {
    func testChosenPolicyMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let outURL = try outputCopyOfV1(named: "ledger_v2.sqlite")
        let shownV1 = try displayedCentsPerWallet(v1At: outURL)

        /*
        	First I'll open ledger_v2.sqlite through the default DatabaseManager initializer to trigger the quarantine migration automatically
        */
        let manager = try DatabaseManager(path: outURL.path)

        try manager.reader.read { db in
            /*
            	Next I'll verify both migrations ran, all five thousand records are accounted for, and the twelve flagged IDs match golden_snapshot.json
            */
            let applied = try DatabaseManager.migrator(policy: .quarantine).appliedMigrations(db)
            XCTAssertEqual(applied, ["v1-initial", "v2-amount-cents"])

            let migratedCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"transaction\"") ?? 0
            let quarantinedCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM migration_flag WHERE action = 'quarantined'") ?? 0
            XCTAssertEqual(migratedCount, 4988)
            XCTAssertEqual(quarantinedCount, 12)
            XCTAssertEqual(migratedCount + quarantinedCount, 5000)

            let flaggedIds = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(flaggedIds, snapshot.flaggedTransactionIds.sorted())

            /*
            	Then for each wallet, I'll assert exact integer-cent equality on clean rows and verify cent-level traceability back to version one
            */
            for wallet in snapshot.wallets {
                let cleanAfter = try Int64.fetchOne(db, sql: """
                    SELECT COALESCE(SUM(amountCents), 0) FROM "transaction" WHERE walletId = ?
                    """, arguments: [wallet.id]) ?? 0
                XCTAssertEqual(cleanAfter, wallet.cleanRowsBalanceCents)

                let quarantined = try String.fetchAll(db, sql: """
                    SELECT storedValue FROM migration_flag
                    WHERE walletId = ? AND action = 'quarantined' AND storedValue != 'nan'
                    """, arguments: [wallet.id])
                    .reduce(Decimal(0)) { $0 + Decimal(string: $1)! }

                var reconstructed = Decimal(cleanAfter) / 100 + quarantined
                var redisplayed = Decimal()
                NSDecimalRound(&redisplayed, &reconstructed, 2, .bankers)
                XCTAssertEqual(redisplayed * 100, Decimal(shownV1[wallet.id] ?? 0))
            }

            /*
            	Finally I'll confirm both version one indexes were recreated and run a foreign-key check with zero errors
            */
            let indexes = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'transaction'
                """)
            XCTAssertTrue(indexes.contains("transaction_on_walletId"))
            XCTAssertTrue(indexes.contains("transaction_on_occurredAt"))

            let fkErrors = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            XCTAssertTrue(fkErrors.isEmpty)
        }
    }
}
