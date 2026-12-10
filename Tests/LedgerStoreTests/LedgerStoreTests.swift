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
            XCTAssertEqual(try DatabaseManager.migrator.appliedMigrations(db), ["v1-initial"])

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
        try transactions.insert(Transaction(walletId: cashId, amount: 4.5, category: "Coffee", occurredAt: day))
        try transactions.insert(Transaction(walletId: cashId, amount: 12, category: "lunch", note: "w/ team", occurredAt: day.addingTimeInterval(3600)))
        try transactions.insert(Transaction(walletId: bankId, amount: 1200, category: "Salary", occurredAt: day))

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
        for amount in [25.0, 10.5, -5.5, 100.0] {
            try transactions.insert(Transaction(walletId: walletId, amount: amount, category: "Food", occurredAt: now))
        }

        XCTAssertEqual(try transactions.balance(for: walletId), 130.0, accuracy: 0.001)
    }

    func testBalanceOfEmptyWalletIsZero() throws {
        let wallets = WalletRepository(database: database)
        let transactions = TransactionRepository(database: database)
        let walletId = try XCTUnwrap(wallets.insert(Wallet(name: "Empty")).id)

        XCTAssertEqual(try transactions.balance(for: walletId), 0)
    }
}

// MARK: - Shared test helpers (used by PolicyTests)

/// The shape of Fixtures/golden_snapshot.json.
struct Snapshot: Decodable {
    struct Wallet: Decodable {
        let id: Int64
        let name: String
        let cleanRowsBalanceCents: Int64
    }
    let wallets: [Wallet]
    let flaggedTransactionIds: [Int64]
}

/// The package's Fixtures folder.
let fixtures = URL(fileURLWithPath: #filePath + "/../../../Fixtures").standardized

/// Loads Fixtures/golden_snapshot.json.
func loadSnapshot() throws -> Snapshot {
    let data = try Data(contentsOf: fixtures.appendingPathComponent("golden_snapshot.json"))
    return try JSONDecoder().decode(Snapshot.self, from: data)
}

/// The balance version one showed for a wallet, rounded half-even like the app.
func shownCents(_ walletId: Int64) throws -> Int64 {
    let v1 = try DatabaseQueue(path: fixtures.path + "/ledger_v1.sqlite")
    let total = try v1.read { db in
        try Double.fetchOne(db, sql: #"SELECT SUM(amount) FROM "transaction" WHERE walletId = ?"#, arguments: [walletId])!
    }
    return BalanceFormatter.displayedCents(for: total)
}

/// Copies ledger_v1.sqlite to `path`, replacing any old copy, and returns the path.
func copyV1(to path: String) throws -> String {
    try? FileManager.default.removeItem(atPath: path)
    try FileManager.default.copyItem(atPath: fixtures.path + "/ledger_v1.sqlite", toPath: path)
    return path
}

/// Compares one migrated wallet with the balance version one showed.
func check(_ db: Database, _ wallet: Snapshot.Wallet) throws -> (after: Int64, change: Int64, traceable: Bool) {
    let shown = try shownCents(wallet.id)
    let after = try Int64.fetchOne(db, sql: #"SELECT SUM(amountCents) FROM "transaction" WHERE walletId = ?"#, arguments: [wallet.id])!
    let quarantined = try Double.fetchOne(db, sql: "SELECT TOTAL(storedValue) FROM migration_flag WHERE walletId = ? AND action = 'quarantined'", arguments: [wallet.id])!
    let traced = BalanceFormatter.displayedCents(for: Double(after) / 100 + quarantined)
    return (after, after - shown, traced == shown)
}
