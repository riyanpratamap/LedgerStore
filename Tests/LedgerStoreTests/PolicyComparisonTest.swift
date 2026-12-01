import Foundation
import GRDB
import XCTest
@testable import LedgerStore

/*
	First I'll resolve the Fixtures directory relative to this test file so I can load the baseline files
*/
let fixturesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

/*
	Next I'll define a Decodable model for golden_snapshot.json to verify clean wallet balances and flagged IDs
*/
struct GoldenSnapshot: Decodable {
    struct Wallet: Decodable {
        let id: Int64
        let name: String
        let cleanRowsBalanceCents: Int64
    }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

/*
	I'll add a small helper to decode golden_snapshot.json from the Fixtures folder
*/
func loadSnapshot() throws -> GoldenSnapshot {
    let data = try Data(contentsOf: fixturesURL.appendingPathComponent("golden_snapshot.json"))
    return try JSONDecoder().decode(GoldenSnapshot.self, from: data)
}

/*
	Now I'll write freshCopyOfV1 so each policy runs against a throwaway SQLite copy without touching the original
*/
func freshCopyOfV1() throws -> URL {
    let copy = FileManager.default.temporaryDirectory
        .appendingPathComponent("ledger-\(UUID().uuidString).sqlite")
    try FileManager.default.copyItem(
        at: fixturesURL.appendingPathComponent("ledger_v1.sqlite"),
        to: copy
    )
    return copy
}

/*
	Next I'll add outputCopyOfV1 to write the final migrated database into the Output folder later
*/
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

/*
	Finally I'll measure what version one displayed per wallet using BalanceFormatter so Standard B uses the exact app rounding
*/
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

/*
	Now I'll define the test class to run every ContestedRowPolicy against an isolated copy of ledger_v1.sqlite
*/
final class PolicyComparisonTests: XCTestCase {
    func testComparePolicies() throws {
        let snapshot = try loadSnapshot()
        for policy in ContestedRowPolicy.allCases {
            let copy = try freshCopyOfV1()
            let shownV1 = try displayedCentsPerWallet(v1At: copy)
            let manager = try DatabaseManager(path: copy.path, policy: policy)

            /*
            	Next I'll read the migrated database to count total records and evaluate each wallet
            */
            try manager.reader.read { db in
                let txCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"transaction\"") ?? 0
                let quarCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM migration_flag WHERE action = 'quarantined'") ?? 0

                /*
                	For each wallet, I'll check clean-row exactness, version one display change, and cent-level traceability
                */
                for wallet in snapshot.wallets {
                    let after = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction" WHERE walletId = ?
                        """, arguments: [wallet.id]) ?? 0
                    let clean = try Int64.fetchOne(db, sql: """
                        SELECT COALESCE(SUM(amountCents), 0) FROM "transaction"
                        WHERE walletId = ? AND id NOT IN (SELECT id FROM migration_flag)
                        """, arguments: [wallet.id]) ?? 0

                    /*
                    	I'll sum non-nan quarantined amounts using Decimal so binary float noise never skews half-even rounding
                    */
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

                    print("\(policy) | \(wallet.name) | records=\(txCount + quarCount) | A=\(clean == wallet.cleanRowsBalanceCents) | shownV1=\(shown) | after=\(after) | Bchange=\(after - shown) | traceable=\(traceable)")
                }

                /*
                	Finally, when running quarantine, I'll print all twelve migration_flag rows for our report
                */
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
