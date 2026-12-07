/* I'll import GRDB, XCTest, and LedgerStore, so this test can open databases and call the app code. */
import GRDB
import XCTest
@testable import LedgerStore

final class PolicyTests: XCTestCase {
    /* I'll create migrate function to open a fresh copy of the old database with a policy, since the original file must stay untouched. */
    func migrate(_ policy: ContestedRowPolicy, to path: String) throws -> DatabaseManager {
        try DatabaseManager(path: copyV1(to: path), policy: policy)
    }

    /* I'll create check function to measure one wallet, starting with the version one balance from shownCents, since that's the baseline for Standard B. */
    func check(_ db: Database, _ wallet: Snapshot.Wallet) throws -> (a: Bool, change: Int64, traceable: Bool) {
        let shown = try shownCents(wallet.id)

        /* I'll read the new balance and the clean-row balance, for Standard A, since flagged rows shouldn't count there. */
        let after = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ?"#, arguments: [wallet.id])!
        let clean = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)"#, arguments: [wallet.id])!
        
        /* I'll add the quarantined amounts back to the new balance, to test traceability, since every cent users saw must still be accounted for. */
        let quarantined = try Double.fetchOne(db, sql: "SELECT TOTAL(storedValue) FROM migration_flag WHERE walletId = ? AND action = 'quarantined'", arguments: [wallet.id])!
        let traced = BalanceFormatter.displayedCents(for: Double(after) / 100 + quarantined)
        return (clean == wallet.cleanRowsBalanceCents, after - shown, traced == shown)
    }

    /*
        STOP, Look at the doc!
    */

    /* I'll create testComparePolicies to run all three policies on fresh copies, since I want to compare them side by side before choosing. */
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let manager = try migrate(policy, to: NSTemporaryDirectory() + "\(policy).sqlite")
            
            /* I'll print the policy, wallet, balance change, and traceability on one line, since that's what I'll read in Stage 3C. */
            try manager.reader.read { db in
                for wallet in snapshot.wallets {
                    let result = try check(db, wallet)
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }
    }

    /*
        STOP, Look at the doc!
    */

    /* I'll create the acceptance test to migrate with quarantine into the Output folder from Stage 4, since that's the final database I deliver. */
    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let manager = try migrate(.quarantine, to: fixtures.path + "/../Output/ledger_v2.sqlite")

        try manager.reader.read { db in
            /* I'll check that every row was migrated or flagged, since no record may be lost. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)
            
            /* I'll check every wallet for Standard A and traceability, since those are my acceptance criteria. */
            for wallet in snapshot.wallets {
                let result = try check(db, wallet)
                XCTAssertTrue(result.a)
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
