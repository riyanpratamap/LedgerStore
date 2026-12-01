import GRDB
import XCTest
@testable import LedgerStore

final class LedgerStoreTests: XCTestCase {
    private var tempDir: URL!
    private var database: DatabaseManager!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LedgerStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        database = try DatabaseManager(path: tempDir.appendingPathComponent("ledger.sqlite").path, policy: .quarantine)
    }

    override func tearDownWithError() throws {
        database = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMigratorRunsOnEmptyDatabase() throws {
        let queue = try DatabaseQueue()
        _ = try DatabaseManager(writer: queue, policy: .quarantine)

        try queue.read { db in
            XCTAssertTrue(try db.tableExists("wallet"))
            XCTAssertTrue(try db.tableExists("transaction"))
            XCTAssertEqual(try DatabaseManager.migrator(policy: .quarantine).appliedMigrations(db), ["v1-initial", "v2-amount-cents"])

            let indexed = try db.indexes(on: "transaction").map(\.columns)
            XCTAssertTrue(indexed.contains(["walletId"]))
            XCTAssertTrue(indexed.contains(["occurredAt"]))

            let fks = try db.foreignKeys(on: "transaction")
            XCTAssertEqual(fks.count, 1)
            XCTAssertEqual(fks.first?.destinationTable, "wallet")
        }
    }

    func testInsertAndFetchByWallet() throws {
        let wallets = WalletRepository(database: database)
        let transactions = TransactionRepository(database: database)

        let cash = try wallets.insert(Wallet(name: "Cash"))
        let bank = try wallets.insert(Wallet(name: "Bank"))
        let cashId = try XCTUnwrap(cash.id)
        let bankId = try XCTUnwrap(bank.id)

        let day = Date(timeIntervalSince1970: 1_700_000_000)
        try transactions.insert(Transaction(walletId: cashId, amountCents: 450, category: "Coffee", occurredAt: day))
        try transactions.insert(Transaction(walletId: cashId, amountCents: 1200, category: "lunch", note: "w/ team", occurredAt: day.addingTimeInterval(3600)))
        try transactions.insert(Transaction(walletId: bankId, amountCents: 120_000, category: "Salary", occurredAt: day))

        let fetched = try transactions.fetch(walletId: cashId)
        XCTAssertEqual(fetched.count, 2)
        XCTAssertEqual(fetched.map(\.category), ["lunch", "Coffee"])
        XCTAssertEqual(fetched.first?.note, "w/ team")
        XCTAssertNil(fetched.last?.note)
        XCTAssertEqual(try wallets.fetchAll().map(\.name), ["Cash", "Bank"])
    }

    func testBalanceOfSmallWallet() throws {
        let wallets = WalletRepository(database: database)
        let transactions = TransactionRepository(database: database)
        let walletId = try XCTUnwrap(wallets.insert(Wallet(name: "Groceries")).id)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for cents: Int64 in [2500, 1050, -550, 10_000] {
            try transactions.insert(Transaction(walletId: walletId, amountCents: cents, category: "Food", occurredAt: now))
        }

        XCTAssertEqual(try transactions.balance(for: walletId), 13_000)
    }

    func testBalanceOfEmptyWalletIsZero() throws {
        let wallets = WalletRepository(database: database)
        let transactions = TransactionRepository(database: database)
        let walletId = try XCTUnwrap(wallets.insert(Wallet(name: "Empty")).id)

        XCTAssertEqual(try transactions.balance(for: walletId), 0)
    }

    /// Migrates a copy of the shipped v1 fixture and checks it against golden_snapshot.json.
    func testAmountCentsMigrationMatchesGoldenSnapshot() throws {
        let fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
        let copy = tempDir.appendingPathComponent("ledger_v1_copy.sqlite")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("ledger_v1.sqlite"), to: copy)

        let golden = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json"))
            ) as? [String: Any]
        )

        let migrated = try DatabaseManager(path: copy.path, policy: .quarantine)
        let transactions = TransactionRepository(database: migrated)

        try migrated.reader.read { db in
            XCTAssertEqual(
                try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "transaction""#),
                golden["cleanTransactionCount"] as? Int
            )
            XCTAssertEqual(
                try Int64.fetchAll(db, sql: "SELECT id FROM migration_flag ORDER BY id"),
                (golden["flaggedTransactionIds"] as? [Int])?.map(Int64.init)
            )

            let flagged = try XCTUnwrap(golden["flaggedTransactions"] as? [[String: Any]])
            let rows = try Row.fetchAll(db, sql: "SELECT id, walletId, storedValue, reason FROM migration_flag ORDER BY id")
            XCTAssertEqual(rows.count, flagged.count)
            for (row, expected) in zip(rows, flagged) {
                XCTAssertEqual(row["id"] as Int64, Int64(expected["id"] as! Int))
                XCTAssertEqual(row["walletId"] as Int64, Int64(expected["walletId"] as! Int))
                XCTAssertEqual(row["storedValue"] as String, expected["storedValue"] as? String)
                XCTAssertEqual(row["reason"] as String, expected["reason"] as? String)
            }
        }

        let wallets = try XCTUnwrap(golden["wallets"] as? [[String: Any]])
        for wallet in wallets {
            let id = Int64(wallet["id"] as! Int)
            XCTAssertEqual(
                try transactions.balance(for: id),
                Int64(wallet["cleanRowsBalanceCents"] as! Int),
                "wallet \(id)"
            )
            XCTAssertEqual(
                try transactions.fetch(walletId: id).count,
                wallet["cleanTransactionCount"] as? Int,
                "wallet \(id)"
            )
        }
    }
}
