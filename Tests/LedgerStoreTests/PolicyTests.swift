/* At the top of the new file, I'll import GRDB, since the test reads the database. */
import GRDB
/* Below it, I'll import XCTest, for the test case and the asserts. */
import XCTest
/* Then I'll import LedgerStore as testable, so the test can reach the app's internal code. */
@testable import LedgerStore

/* Below the imports, I'll create final class PolicyTests, a new XCTestCase, so these tests stay apart from the old ones. */
final class PolicyTests: XCTestCase {
    /* Inside the class, I'll add func testComparePolicies, one test that compares all three policies. */

    func testComparePolicies() throws {
        /* As the first line, I'll create snapshot with loadSnapshot, to get the wallet list. */
        let snapshot = try loadSnapshot()

        /* Then I'll loop for each policy in ContestedRowPolicy allCases, so all three get tested. */
        for policy in ContestedRowPolicy.allCases {

            /* Inside the loop, I'll create manager, a DatabaseManager on a fresh copyV1 in the temp folder, with this policy, so the comparison is fair. */
            let manager = try DatabaseManager(path: copyV1(to: NSTemporaryDirectory() + "\(policy).sqlite"), policy: policy)

            /* Then I'll open manager's reader with read, since the test only reads. */
            try manager.reader.read { db in

                /* Inside it, I'll loop for each wallet in snapshot wallets. */
                for wallet in snapshot.wallets {
                    /* I'll create result by calling check with db and the wallet. check is the helper at the bottom of LedgerStoreTests. */
                    let result = try check(db, wallet)

                    /* Then I'll print the policy, the wallet name, result change and result traceable, so I can compare them in the terminal. */
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }

        /*
            STOP, Look at the doc!
        */

        /* Right after the closing brace of the policy loop, I'll create final, a DatabaseManager on a copyV1 in the Output folder, since it's the final database. I pass no policy, so it uses the new default, quarantine. */
        let final = try DatabaseManager(path: copyV1(to: fixtures.path + "/../Output/ledger_v2.sqlite"))

        /* Then I'll open final's reader with read. */
        try final.reader.read { db in
            /* Inside it, I'll create migrated, the count of rows left in transaction. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!

            /* Next, I'll create flagged, the IDs saved in migration_flag, in order. */
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")

            /* Now I'll assert migrated plus flagged count equals five thousand, so no row is lost. */
            XCTAssertEqual(migrated + flagged.count, 5000)

            /* Then I'll assert flagged equals the snapshot's flaggedTransactionIds, so the twelve IDs match. */
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)

            /* Then I'll loop for each wallet in snapshot wallets again. */
            for wallet in snapshot.wallets {
                /* I'll create result by calling check with db and the wallet. */
                let result = try check(db, wallet)

                /* I'll assert result after equals the wallet's cleanRowsBalanceCents, for Standard A. */
                XCTAssertEqual(result.after, wallet.cleanRowsBalanceCents)

                /* Then I'll assert result traceable is true, my fallback for Standard B. */
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
