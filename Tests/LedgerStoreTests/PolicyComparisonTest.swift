import Foundation
import GRDB
import XCTest
@testable import LedgerStore

/* First, I find the Fixtures folder relative to this test file, so the tests can load the input files */
let fixturesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

/* Next, a small model for golden_snapshot.json, with the clean balance of each wallet and the flagged IDs */
struct GoldenSnapshot: Decodable {
    struct Wallet: Decodable {
        let id: Int64
        let name: String
        let cleanRowsBalanceCents: Int64
    }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

/* This helper reads and decodes the snapshot file */
func loadSnapshot() throws -> GoldenSnapshot {
    let data = try Data(contentsOf: fixturesURL.appendingPathComponent("golden_snapshot.json"))
    return try JSONDecoder().decode(GoldenSnapshot.self, from: data)
}

/* freshCopyOfV1 makes a throwaway copy of the version one database, so each policy runs without touching the original */
func freshCopyOfV1() throws -> URL {
    let copy = FileManager.default.temporaryDirectory
        .appendingPathComponent("ledger-\(UUID().uuidString).sqlite")
    try FileManager.default.copyItem(
        at: fixturesURL.appendingPathComponent("ledger_v1.sqlite"),
        to: copy
    )
    return copy
}

/* outputCopyOfV1 does the same, but saves the copy in the Output folder. The acceptance test uses it later */
func outputCopyOfV1(named fileName: String) throws -> URL {
    let outputDir = fixturesURL.deletingLastPathComponent().appendingPathComponent("Output")
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let dest = outputDir.appendingPathComponent(fileName)
    if FileManager.default.fileExists(atPath: dest.path) {
        try FileManager.default.removeItem(at: dest)
    }
    try FileManager.default.copyItem(
        at: fixturesURL.appendingPathComponent("ledger_v1.sqlite"),
        to: dest
    )
    return dest
}

/* Last, I measure what version one showed for each wallet. I sum the raw amounts and format them with BalanceFormatter, so Standard B uses the app's real rounding */
func displayedCentsPerWallet(v1At url: URL) throws -> [Int64: Int64] {
    let queue = try DatabaseQueue(path: url.path)
    return try queue.read { db in
        let rows = try Row.fetchAll(db, sql: """
            SELECT walletId, COALESCE(SUM(amount), 0) AS total
            FROM "transaction" GROUP BY walletId
            """)
        return Dictionary(uniqueKeysWithValues: rows.map {
            ($0["walletId"] as Int64, BalanceFormatter.displayedCents(for: $0["total"]))
        })
    }
}


// PART 2!!!

/* Now the test class. It runs every policy against its own copy of ledger_v1.sqlite */
final class PolicyComparisonTests: XCTestCase {
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let copy = try freshCopyOfV1()
            /* Before migrating, I record what version one showed. Then I open the copy with the policy, which runs the migration */
            let shownV1 = try displayedCentsPerWallet(v1At: copy)
            let manager = try DatabaseManager(path: copy.path, policy: policy)

            try manager.reader.read { db in
                /* Next, I count the migrated rows and the quarantined rows, to check that all five thousand records are accounted for */
                let txCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"transaction\"") ?? 0
                let quarCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM migration_flag WHERE action = 'quarantined'") ?? 0

                for wallet in snapshot.wallets {
                    /* For each wallet, I read the new balance, and the balance of clean rows only for Standard A */
                    let after = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction" WHERE walletId = ?
                        """, arguments: [wallet.id]) ?? 0
                    let clean = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction"
                        WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)
                        """, arguments: [wallet.id]) ?? 0

                    /* Then I add up the quarantined amounts with Decimal, put them back on the new balance, and round half-even. If that matches version one, the wallet is traceable */
                    let quarantined = try String.fetchAll(db, sql: """
                        SELECT storedValue FROM migration_flag
                        WHERE walletId = ? AND action = 'quarantined' AND storedValue != 'nan'
                        """, arguments: [wallet.id])
                        .reduce(Decimal(0)) { $0 + Decimal(string: $1)! }

                    let shown = shownV1[wallet.id] ?? 0
                    var total = Decimal(after) / 100 + quarantined
                    var redisplayed = Decimal()
                    NSDecimalRound(&redisplayed, &total, 2, .bankers)
                    let traceable = redisplayed * 100 == Decimal(shown)

                    /* I print one line per wallet, so we can compare the policies in the terminal */
                    print("\(policy) | \(wallet.name) | records=\(txCount + quarCount) | A=\(clean == wallet.cleanRowsBalanceCents) | shownV1=\(shown) | after=\(after) | Bchange=\(after - shown) | traceable=\(traceable)")
                }

                /* For quarantine only, I also print all twelve flagged rows for the report */
                if policy == .quarantine {
                    let flags = try Row.fetchAll(db, sql: "SELECT id, walletId, storedValue, reason, action FROM migration_flag ORDER BY id")
                    for f in flags {
                        print("FLAG | id=\(f["id"]!) | wallet=\(f["walletId"]!) | stored=\(f["storedValue"]!) | reason=\(f["reason"]!) | action=\(f["action"]!)")
                    }
                }
            }
        }
    }
}
