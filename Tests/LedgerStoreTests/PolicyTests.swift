/* At the top of this new file, I'll import GRDB, XCTest, and LedgerStore, so the test can open databases and call the app code. */
import GRDB
import XCTest
@testable import LedgerStore

final class PolicyTests: XCTestCase {
    /* 
        Inside the class, I'll create migrate. 
        It opens a fresh copy of the old database with one policy, since the original in Fixtures must stay untouched. 
    */
    func migrate(_ policy: ContestedRowPolicy, to path: String) throws -> DatabaseManager {
        try DatabaseManager(path: copyV1(to: path), policy: policy)
    }

    /* Below migrate, I'll create check to measure one wallet. 
    It starts with the version one balance from shownCents, since that's what users saw, and my baseline for Standard B. */
    func check(_ db: Database, _ wallet: Snapshot.Wallet) throws -> (a: Bool, change: Int64, traceable: Bool) {
        let shown = try shownCents(wallet.id)

        /* Next, I'll read the new balance for this wallet, which is what users will see after the migration. */
        let after = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ?"#, arguments: [wallet.id])!
        /* For clean, I'll leave out every flagged row, since Standard A only covers clean rows. */
        let clean = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)"#, arguments: [wallet.id])!
        
        /* Last, I'll add the quarantined amounts back to the new balance. If that matches what users saw, every cent is still traceable. */
        let quarantined = try Double.fetchOne(db, sql: "SELECT TOTAL(storedValue) FROM migration_flag WHERE walletId = ? AND action = 'quarantined'", arguments: [wallet.id])!
        let traced = BalanceFormatter.displayedCents(for: Double(after) / 100 + quarantined)
        /* I'll return three answers, Standard A, the balance change for Standard B, and traceability, so both tests can use them. */
        return (clean == wallet.cleanRowsBalanceCents, after - shown, traced == shown)
    }

    /*
        STOP, Look at the doc!
    */

    /* Below the helpers, I'll create testComparePolicies. It runs all three policies on fresh copies of the same data, so the comparison is fair. */
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let manager = try migrate(policy, to: NSTemporaryDirectory() + "\(policy).sqlite")
            
            /* For each policy, I'll check every wallet and print one line in the terminal. 
            Each line shows the policy, wallet, balance change, and traceability, which I'll read in Stage 3. */
            try manager.reader.read { db in
                for wallet in snapshot.wallets {
                    let result = try check(db, wallet)
                    /* Then i will print the detail of them */
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }
    }

    /*
        STOP, Look at the doc!
    */

    /* At the end of the class, I'll create the acceptance test. It migrates with quarantine into the Output folder from Stage 4, 
    since that's the final database I deliver. */
    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let manager = try migrate(.quarantine, to: fixtures.path + "/../Output/ledger_v2.sqlite")

        try manager.reader.read { db in
            /* First, I'll count the migrated rows and list the flagged IDs. */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            /* Together they must make five thousand, and the flagged IDs must match the snapshot, since no record may be lost. */
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds)
            
            /* Then I'll check every wallet for Standard A and traceability, since those are my acceptance criteria. */
            for wallet in snapshot.wallets {
                let result = try check(db, wallet)
                XCTAssertTrue(result.a)
                XCTAssertTrue(result.traceable)
            }
        }
    }
}
