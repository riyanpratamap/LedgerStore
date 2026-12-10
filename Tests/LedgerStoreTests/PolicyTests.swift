/* In the new file, at the top, I'll import the test tools and the app code. */
import GRDB
import XCTest
@testable import LedgerStore
/* Below the imports, I'll create the class, and inside it the comparison test. */
final class PolicyTests: XCTestCase {
    func testComparePolicies() throws {
        /* At the top of the test, I'll load the golden snapshot, for the wallet list. */
        let snapshot = try loadSnapshot()
        /* Below it, I'll loop over all three policies. Inside the loop, each one gets its own fresh copy of the old database, so the comparison is fair. */
        for policy in ContestedRowPolicy.allCases {
            let manager = try DatabaseManager(path: copyV1(to: NSTemporaryDirectory() + "\(policy).sqlite"), policy: policy)
            /* Inside the read block, for every wallet, I'll call check, the helper at the bottom of LedgerStoreTests, and print one line to compare in the terminal. */
            try manager.reader.read { db in
                for wallet in snapshot.wallets {
                    let result = try check(db, wallet)
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }

        /*
            STOP, Look at the doc!
        */

        /* Right after the closing brace of the policy loop, I'll migrate once more with no policy, so it uses the new default, quarantine. It goes into Output, since it's the final database. */
        let final = try DatabaseManager(path: copyV1(to: fixtures.path + "/../Output/ledger_v2.sqlite"))
        try final.reader.read { db in
            /* Inside the read block, I'll check that no row is lost, and the flagged IDs match the snapshot. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)
            /* Below those, I'll check every wallet matches the snapshot to the cent, for Standard A, and stays traceable. */
            for wallet in snapshot.wallets {
                let result = try check(db, wallet)
                XCTAssertEqual(result.after, wallet.cleanRowsBalanceCents)
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
