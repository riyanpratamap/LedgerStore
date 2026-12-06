import Foundation
import GRDB
import XCTest
@testable import LedgerStore

/* Now I'm creating PolicyTests.swift in the Tests folder. First, a small model for golden_snapshot.json, with each wallet's clean balance and the twelve flagged IDs */
struct Snapshot: Decodable {
    struct Wallet: Decodable { let id: Int64; let name: String; let cleanRowsBalanceCents: Int64 }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

final class PolicyTests: XCTestCase {
    /* This points to the Fixtures folder, relative to this test file */
    let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    /* This helper reads the golden snapshot */
    func loadSnapshot() throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json")))
    }

    /* migratedCopy copies the version one database to a fresh file, so the original fixture is never touched */
    func migratedCopy(_ policy: ContestedRowPolicy, at url: URL) throws -> (DatabaseManager, [Int64: Int64]) {
        /* I clear any old copy and its WAL files first, so every run starts clean */
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("ledger_v1.sqlite"), to: url)
        /* Before migrating, I record what each wallet showed in version one, using BalanceFormatter's real half-even rounding. Then I migrate with the chosen policy */
        let shownV1 = try DatabaseQueue(path: url.path).read { db in
            try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: #"SELECT walletId, SUM(amount) AS total FROM "transaction" GROUP BY walletId"#)
                .map { ($0["walletId"] as Int64, BalanceFormatter.displayedCents(for: $0["total"])) })
        }
        return (try DatabaseManager(path: url.path, policy: policy), shownV1)
    }

    /* traceable checks the fallback standard. It adds the quarantined values back to the new balance, rounds half-even, and compares with what version one showed */
    func traceable(_ db: Database, wallet: Int64, after: Int64, shown: Int64) throws -> Bool {
        var total = try String.fetchAll(db, sql: """
            SELECT storedValue FROM migration_flag
            WHERE walletId = ? AND action = 'quarantined' AND storedValue != 'nan'
            """, arguments: [wallet]).reduce(Decimal(after) / 100) { $0 + Decimal(string: $1)! }
        var redisplayed = Decimal()
        NSDecimalRound(&redisplayed, &total, 2, .bankers)
        return redisplayed * 100 == Decimal(shown)
    }

    /* testComparePolicies runs all three policies, each on its own copy, and prints one line per wallet */
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(policy).sqlite")
            let (manager, shownV1) = try migratedCopy(policy, at: url)
            for wallet in snapshot.wallets {
                /* For each wallet, I read the new balance through TransactionRepository */
                let after = try TransactionRepository(database: manager).balance(for: wallet.id)
                let shown = shownV1[wallet.id]!
                try manager.reader.read { db in
                    /* Standard A looks at clean rows only, so I leave out every flagged ID */
                    let clean = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction"
                        WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)
                        """, arguments: [wallet.id])!
                    let ok = try traceable(db, wallet: wallet.id, after: after, shown: shown)
                    /* I print Standard A, the change from version one for Standard B, and traceability. I expect no policy to keep every wallet at zero change */
                    print("\(policy) | \(wallet.name) | A=\(clean == wallet.cleanRowsBalanceCents) | shownV1=\(shown) | after=\(after) | Bchange=\(after - shown) | traceable=\(ok)")
                }
            }
        }
    }

    /* This is the Stage 5 acceptance test. It runs the default policy, quarantine, and writes the final database to Output/ledger_v2.sqlite */
    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let output = fixtures.deletingLastPathComponent().appendingPathComponent("Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let (manager, shownV1) = try migratedCopy(.quarantine, at: output.appendingPathComponent("ledger_v2.sqlite"))
        try manager.reader.read { db in
            /* First, all five thousand records must be accounted for, and the flagged IDs must match the snapshot exactly */
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds.sorted())
        }
        /* Then every wallet must match the snapshot to the exact cent, and trace back to what version one showed. I expect all six tests to pass */
        for wallet in snapshot.wallets {
            let after = try TransactionRepository(database: manager).balance(for: wallet.id)
            XCTAssertEqual(after, wallet.cleanRowsBalanceCents)
            try manager.reader.read { db in
                XCTAssertTrue(try traceable(db, wallet: wallet.id, after: after, shown: shownV1[wallet.id]!))
            }
        }
    }
}
