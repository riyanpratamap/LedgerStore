/* In the new file, on lines 1 to 3, I'll import the test tools and the app code. */
import GRDB
import XCTest
@testable import LedgerStore
/* On line 4, I'll create the class. On line 5, inside it, I'll add the comparison test. */
final class PolicyTests: XCTestCase {
    func testComparePolicies() throws {
        /* On line 6, I'll load the golden snapshot, for the wallet list. */
        let snapshot = try loadSnapshot()
        /* On line 7, I'll loop over all three policies. On line 8, each one gets its own fresh copy of the old database, so the comparison is fair. */
        for policy in ContestedRowPolicy.allCases {
            let manager = try DatabaseManager(path: copyV1(to: NSTemporaryDirectory() + "\(policy).sqlite"), policy: policy)
            /* On lines 9 to 12, for every wallet, I'll call check, the helper at the bottom of LedgerStoreTests, and print one line to compare in the terminal. */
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

        /* On new line 16, below the for loop, I'll migrate once more with no policy, so it uses the new default, quarantine. It goes into Output, since it's the final database. */
        let final = try DatabaseManager(path: copyV1(to: fixtures.path + "/../Output/ledger_v2.sqlite"))
        try final.reader.read { db in
            /* On lines 18 to 21, I'll check that no row is lost, and the flagged IDs match the snapshot. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)
            /* On lines 22 to 25, I'll check every wallet matches the snapshot to the cent, for Standard A, and stays traceable. */
            for wallet in snapshot.wallets {
                let result = try check(db, wallet)
                XCTAssertEqual(result.after, wallet.cleanRowsBalanceCents)
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
