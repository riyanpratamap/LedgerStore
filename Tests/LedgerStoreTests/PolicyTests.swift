/* I'll import GRDB, XCTest, and LedgerStore, so this test can open databases and call the app code. */
import GRDB
import XCTest
@testable import LedgerStore

/* I'll create a Snapshot struct to read golden_snapshot.json, since it holds the clean balances and the twelve flagged IDs I check against. */
struct Snapshot: Decodable {
    struct Wallet: Decodable { let id: Int64; let name: String; let cleanRowsBalanceCents: Int64 }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

final class PolicyTests: XCTestCase {
    /* I'll add a fixtures path to find the Fixtures folder, since every test reads its files from there. */
    let fixtures = URL(fileURLWithPath: #filePath + "/../../../Fixtures").standardized

    /* I'll create loadSnapshot to load the snapshot file, since both tests need it. */
    func loadSnapshot() throws -> Snapshot {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json"))
        return try JSONDecoder().decode(Snapshot.self, from: data)
    }

    /* I'll create migrate to copy the old database and open it with a policy, since the original file must stay untouched. */
    func migrate(_ policy: ContestedRowPolicy, to path: String) throws -> DatabaseManager {
        try? FileManager.default.removeItem(atPath: path)
        try FileManager.default.copyItem(atPath: fixtures.path + "/ledger_v1.sqlite", toPath: path)
        return try DatabaseManager(path: path, policy: policy)
    }

    /* I'll create check to measure one wallet, starting with the balance users saw in version one, since that's the baseline for Standard B. */
    func check(_ db: Database, _ wallet: Snapshot.Wallet) throws -> (a: Bool, change: Int64, traceable: Bool) {
        let v1 = try DatabaseQueue(path: fixtures.path + "/ledger_v1.sqlite")
        let v1Total = try v1.read { v1db in
            try Double.fetchOne(v1db, sql: #"SELECT SUM(amount) FROM "transaction" WHERE walletId = ?"#, arguments: [wallet.id])!
        }
        let shown = BalanceFormatter.displayedCents(for: v1Total)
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
            try manager.reader.read { db in
                for wallet in snapshot.wallets {
                    let result = try check(db, wallet)
                    print("\(policy) | \(wallet.name) | Bchange=\(result.change) | traceable=\(result.traceable)")
                }
            }
        }
    }

    /* I'll create the acceptance test to migrate with quarantine into the Output folder, since that's the final database I deliver. */
    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let output = fixtures.deletingLastPathComponent().appendingPathComponent("Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manager = try migrate(.quarantine, to: output.path + "/ledger_v2.sqlite")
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
