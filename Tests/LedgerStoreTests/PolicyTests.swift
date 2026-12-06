import Foundation
import GRDB
import XCTest
@testable import LedgerStore

struct Snapshot: Decodable {
    struct Wallet: Decodable { let id: Int64; let name: String; let cleanRowsBalanceCents: Int64 }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

final class PolicyTests: XCTestCase {
    let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    func loadSnapshot() throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json")))
    }

    func migratedCopy(_ policy: ContestedRowPolicy, at url: URL) throws -> (DatabaseManager, [Int64: Int64]) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("ledger_v1.sqlite"), to: url)
        let shownV1 = try DatabaseQueue(path: url.path).read { db in
            try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: #"SELECT walletId, SUM(amount) AS total FROM "transaction" GROUP BY walletId"#)
                .map { ($0["walletId"] as Int64, BalanceFormatter.displayedCents(for: $0["total"])) })
        }
        return (try DatabaseManager(path: url.path, policy: policy), shownV1)
    }

    func traceable(_ db: Database, wallet: Int64, after: Int64, shown: Int64) throws -> Bool {
        var total = try String.fetchAll(db, sql: """
            SELECT storedValue FROM migration_flag
            WHERE walletId = ? AND action = 'quarantined' AND storedValue != 'nan'
            """, arguments: [wallet]).reduce(Decimal(after) / 100) { $0 + Decimal(string: $1)! }
        var redisplayed = Decimal()
        NSDecimalRound(&redisplayed, &total, 2, .bankers)
        return redisplayed * 100 == Decimal(shown)
    }

    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(policy).sqlite")
            let (manager, shownV1) = try migratedCopy(policy, at: url)
            for wallet in snapshot.wallets {
                let after = try TransactionRepository(database: manager).balance(for: wallet.id)
                let shown = shownV1[wallet.id]!
                try manager.reader.read { db in
                    let clean = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction"
                        WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)
                        """, arguments: [wallet.id])!
                    let ok = try traceable(db, wallet: wallet.id, after: after, shown: shown)
                    print("\(policy) | \(wallet.name) | A=\(clean == wallet.cleanRowsBalanceCents) | shownV1=\(shown) | after=\(after) | Bchange=\(after - shown) | traceable=\(ok)")
                }
            }
        }
    }

    func testQuarantineMeetsStandards() throws {
        let snapshot = try loadSnapshot()
        let output = fixtures.deletingLastPathComponent().appendingPathComponent("Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let (manager, shownV1) = try migratedCopy(.quarantine, at: output.appendingPathComponent("ledger_v2.sqlite"))
        try manager.reader.read { db in
            let migrated = try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#)!
            let flagged = try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id")
            XCTAssertEqual(migrated + flagged.count, 5000)
            XCTAssertEqual(flagged, snapshot.flaggedTransactionIds.sorted())
        }
        for wallet in snapshot.wallets {
            let after = try TransactionRepository(database: manager).balance(for: wallet.id)
            XCTAssertEqual(after, wallet.cleanRowsBalanceCents)
            try manager.reader.read { db in
                XCTAssertTrue(try traceable(db, wallet: wallet.id, after: after, shown: shownV1[wallet.id]!))
            }
        }
    }
}
