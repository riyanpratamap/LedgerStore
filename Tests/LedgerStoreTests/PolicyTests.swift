/* I'm creating PolicyTests. First, the imports. Foundation, GRDB, XCTest, and LedgerStore with testable. */
import Foundation
import GRDB
import XCTest
@testable import LedgerStore

/* Next, a Snapshot struct that decodes golden_snapshot.json. Each wallet has an ID, a name, and its clean balance in cents. There is also the list of flagged IDs. */
struct Snapshot: Decodable {
    struct Wallet: Decodable { let id: Int64; let name: String; let cleanRowsBalanceCents: Int64 }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

/* Now the PolicyTests class. The fixtures property points to the Fixtures folder, three levels up from this file. */
final class PolicyTests: XCTestCase {
    let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    /* loadSnapshot decodes golden_snapshot.json from the Fixtures folder. */
    func loadSnapshot() throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json")))
    }

    /* migratedCopy takes a policy and a file URL. It returns the migrated database and the balances version one showed. */
    func migratedCopy(_ policy: ContestedRowPolicy, at url: URL) throws -> (DatabaseManager, [Int64: Int64]) {
        /* First, I remove any old copy and its WAL files. Then I copy ledger_v1.sqlite to the URL. */
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("ledger_v1.sqlite"), to: url)
        /* Before migrating, I sum the amount for each wallet, and run it through BalanceFormatter displayedCents. That is the balance version one showed. */
        let shownV1 = try DatabaseQueue(path: url.path).read { db in
            try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: #"SELECT walletId, SUM(amount) AS total FROM "transaction" GROUP BY walletId"#)
                .map { ($0["walletId"] as Int64, BalanceFormatter.displayedCents(for: $0["total"])) })
        }
        /* Then I open the copy with the chosen policy, which runs the migration, and return both. */
        return (try DatabaseManager(path: url.path, policy: policy), shownV1)
    }

    /* traceable checks my fallback. I fetch the stored values of the quarantined rows for this wallet, leaving out nan, and add them to the new balance in dollars. */
    func traceable(_ db: Database, wallet: Int64, after: Int64, shown: Int64) throws -> Bool {
        var total = try String.fetchAll(db, sql: """
            SELECT storedValue FROM migration_flag
            WHERE walletId = ? AND action = 'quarantined' AND storedValue != 'nan'
            """, arguments: [wallet]).reduce(Decimal(after) / 100) { $0 + Decimal(string: $1)! }
        /* Then I round that total half-even to two decimals, and compare it with what version one showed. */
        var redisplayed = Decimal()
        NSDecimalRound(&redisplayed, &total, 2, .bankers)
        return redisplayed * 100 == Decimal(shown)
    }

    /* testComparePolicies loads the snapshot, and loops over all three policies. Each policy gets its own copy in the temp folder. */
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(policy).sqlite")
            let (manager, shownV1) = try migratedCopy(policy, at: url)
            /* For each wallet, I read the new balance through TransactionRepository, and the balance version one showed. */
            for wallet in snapshot.wallets {
                let after = try TransactionRepository(database: manager).balance(for: wallet.id)
                let shown = shownV1[wallet.id]!
                /* Inside a read, I sum amountCents for the clean rows only, leaving out every flagged ID. That is Standard A. */
                try manager.reader.read { db in
                    let clean = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction"
                        WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)
                        """, arguments: [wallet.id])!
                    /* Then I run the traceable check, and print one line with the policy, the wallet, A, the change from version one, and traceable. */
                    let ok = try traceable(db, wallet: wallet.id, after: after, shown: shown)
                    print("\(policy) | \(wallet.name) | A=\(clean == wallet.cleanRowsBalanceCents) | shownV1=\(shown) | after=\(after) | Bchange=\(after - shown) | traceable=\(ok)")
                }
            }
        }
    }

    /* testQuarantineMeetsStandards is the acceptance test for Stage 5. It makes the Output folder, and migrates a copy to Output/ledger_v2.sqlite with quarantine. */
    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let output = fixtures.deletingLastPathComponent().appendingPathComponent("Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let (manager, shownV1) = try migratedCopy(.quarantine, at: output.appendingPathComponent("ledger_v2.sqlite"))
        /* First, migrated rows plus flagged rows must be five thousand, and the flagged IDs must match the snapshot. */
        try manager.reader.read { db in
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds.sorted())
        }
        /* Then, for each wallet, the balance must match the snapshot exactly, and every cent must be traceable to version one. */
        for wallet in snapshot.wallets {
            let after = try TransactionRepository(database: manager).balance(for: wallet.id)
            XCTAssertEqual(after, wallet.cleanRowsBalanceCents)
            try manager.reader.read { db in
                XCTAssertTrue(try traceable(db, wallet: wallet.id, after: after, shown: shownV1[wallet.id]!))
            }
        }
    }
}
