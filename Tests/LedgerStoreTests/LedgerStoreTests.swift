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
        /* In setUp, at the end of the DatabaseManager line, I'll pass policy quarantine, since DatabaseManager has no default policy yet. */
        database = try DatabaseManager(path: tempDir.appendingPathComponent("ledger.sqlite").path, policy: .quarantine)
    }

    override func tearDownWithError() throws {
        database = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMigratorRunsOnEmptyDatabase() throws {
        let queue = try DatabaseQueue()
        /* In testMigratorRunsOnEmptyDatabase, after queue, I'll pass policy quarantine again, for the same reason. */
        _ = try DatabaseManager(writer: queue, policy: .quarantine)

        try queue.read { db in
            XCTAssertTrue(try db.tableExists("wallet"))
            XCTAssertTrue(try db.tableExists("transaction"))
            /* A few lines down in the same test, on the appliedMigrations line, I'll pass the policy, and expect both migrations, since v2-amount-cents now runs right after v1-initial. */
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
        /* In testInsertAndFetchByWallet, on the three insert lines, I'll change each amount label to amountCents, and write each value in cents, so 4.5 becomes 450, since the model now takes cents. */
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
        /* In testBalanceOfSmallWallet, on the for line, I'll loop over cents instead of Doubles. On the insert line below it, I'll pass them as amountCents. */
        for cents: Int64 in [2500, 1050, -550, 10_000] {
            try transactions.insert(Transaction(walletId: walletId, amountCents: cents, category: "Food", occurredAt: now))
        }

        /* On the last line of the same test, I'll expect 13,000 cents with no accuracy argument, since a sum of integers is exact. */
        XCTAssertEqual(try transactions.balance(for: walletId), 13_000)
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
