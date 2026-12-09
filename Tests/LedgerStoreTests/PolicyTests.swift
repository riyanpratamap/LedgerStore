/* At the top, I'll import the test tools and the app code. */
import GRDB
import XCTest
@testable import LedgerStore

final class PolicyTests: XCTestCase {
    /* Inside the class, I'll add migrate, so each policy gets a fresh copy of the old database. */
    func migrate(_ policy: ContestedRowPolicy, to path: String) throws -> DatabaseManager {
        try DatabaseManager(path: copyV1(to: path), policy: policy)
    }

    /* Below it, I'll add check, starting from the balance users saw, for Standard B. */
    func check(_ db: Database, _ wallet: Snapshot.Wallet) throws -> (after: Int64, change: Int64, traceable: Bool) {
        let shown = try shownCents(wallet.id)
        /* I'll read the new balance. */
        let after = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ?"#, arguments: [wallet.id])!
        /* I'll add quarantined money back, to test traceability. */
        let quarantined = try Double.fetchOne(db, sql: "SELECT TOTAL(storedValue) FROM migration_flag WHERE walletId = ? AND action = 'quarantined'", arguments: [wallet.id])!
        let traced = BalanceFormatter.displayedCents(for: Double(after) / 100 + quarantined)
        /* I'll return all three results, so the comparison and the final checks can use them. */
        return (after, after - shown, traced == shown)
    }

    /*
        STOP, Look at the doc!
    */

    /* Below the helpers, I'll run each policy on its own copy, so the comparison is fair. */
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let manager = try migrate(policy, to: NSTemporaryDirectory() + "\(policy).sqlite")
            try manager.reader.read { db in
                /* For every wallet, I'll print one line to compare in the terminal. */
                for wallet in snapshot.wallets {
                    let result = try check(db, wallet)
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }

        /*
            STOP, Look at the doc!
        */

        /* After the loop, I'll migrate once more with quarantine, into Output, since it's the final database. */
        let final = try migrate(.quarantine, to: fixtures.path + "/../Output/ledger_v2.sqlite")
        try final.reader.read { db in
            /* I'll check that no row is lost, and the flagged IDs match the snapshot. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)
            /* Then I'll check every wallet matches the snapshot to the cent, for Standard A, and stays traceable. */
            for wallet in snapshot.wallets {
                let result = try check(db, wallet)
                XCTAssertEqual(result.after, wallet.cleanRowsBalanceCents)
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
