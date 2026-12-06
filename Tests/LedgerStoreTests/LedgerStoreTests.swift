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
        database = try DatabaseManager(path: tempDir.appendingPathComponent("ledger.sqlite").path)
    }

    override func tearDownWithError() throws {
        database = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMigratorRunsOnEmptyDatabase() throws {
        let queue = try DatabaseQueue()
        _ = try DatabaseManager(writer: queue)

        try queue.read { db in
            XCTAssertTrue(try db.tableExists("wallet"))
            XCTAssertTrue(try db.tableExists("transaction"))
            /* In LedgerStoreTests, an empty database should now run both migrations */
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
        /* The sample amounts become cents. Four dollars fifty is four hundred fifty */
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

        /* So this balance is now thirteen thousand cents. Next, I run swift build in the terminal panel, and I expect no errors */
        XCTAssertEqual(try transactions.balance(for: walletId), 13_000)
    }

    func testBalanceOfEmptyWalletIsZero() throws {
        let wallets = WalletRepository(database: database)
        let transactions = TransactionRepository(database: database)
        let walletId = try XCTUnwrap(wallets.insert(Wallet(name: "Empty")).id)

        XCTAssertEqual(try transactions.balance(for: walletId), 0)
    }
}
