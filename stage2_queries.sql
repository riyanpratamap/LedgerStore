-- Stage 2B · Audit the Legacy SQLite Database
-- Run from the LedgerStor folder in the terminal panel, in this order.

-- 1. Shell setup (run the first line in the terminal, then paste the two dot commands)
-- sqlite3 -readonly Fixtures/ledger_v1.sqlite
.headers on
.mode column

-- 2. Check storage classes
SELECT typeof(amount), COUNT(*) FROM "transaction" GROUP BY 1;
SELECT id, walletId, amount FROM "transaction" WHERE typeof(amount) = 'text';

-- 3. Isolate genuine three-decimal rows
SELECT printf('%!.20f', 0.29);

SELECT COUNT(*) FROM "transaction"
WHERE typeof(amount) = 'real' AND amount * 100 != round(amount * 100);

SELECT id, walletId, amount FROM "transaction"
WHERE typeof(amount) = 'real' AND abs(amount * 100 - round(amount * 100)) > 0.001;

-- 4. Verify clean-row balances per wallet
SELECT walletId,
       SUM(CAST(amount * 100 AS INTEGER)) AS naive_cents,
       SUM(CAST(round(amount * 100) AS INTEGER)) AS rounded_cents,
       SUM(CAST(round(amount * 100) AS INTEGER)) - SUM(CAST(amount * 100 AS INTEGER)) AS lost_cents,
       COUNT(*) AS clean_rows
FROM "transaction"
WHERE typeof(amount) = 'real'
  AND abs(amount * 100 - round(amount * 100)) < 0.001
GROUP BY walletId;

-- 5. Check unrounded sums and exit sqlite3
SELECT walletId, SUM(amount) FROM "transaction" GROUP BY walletId;
.quit
