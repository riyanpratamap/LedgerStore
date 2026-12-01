import Foundation
import GRDB
import XCTest
@testable import LedgerStore

final class MigrationAcceptanceTests: XCTestCase {
    func testChosenPolicyMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let outURL = try outputCopyOfV1(named: "ledger_v2.sqlite")
        let shownV1 = try displayedCentsPerWallet(v1At: outURL)

        let manager = try DatabaseManager(path: outURL.path)

        try manager.reader.read { db in
            let applied = try DatabaseManager.migrator(policy: .quarantine).appliedMigrations(db)
            XCTAssertEqual(applied, ["v1-initial", "v2-amount-cents"])

            let migratedCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"transaction\"") ?? 0
            let quarantinedCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM migration_flag WHERE action = 'quarantined'") ?? 0
            XCTAssertEqual(migratedCount, 4988)
            XCTAssertEqual(quarantinedCount, 12)
            XCTAssertEqual(migratedCount + quarantinedCount, 5000)

            let flaggedIds = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(flaggedIds, snapshot.flaggedTransactionIds.sorted())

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
