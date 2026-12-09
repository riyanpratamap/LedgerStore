.headers on
.mode column

.print 'Storage types'
SELECT typeof(amount), COUNT(*) FROM "transaction" GROUP BY 1;

.print ''
.print 'Text rows'
SELECT id, walletId FROM "transaction" WHERE typeof(amount) = 'text';

.print ''
.print 'Three-decimal rows'
SELECT id, walletId, amount FROM "transaction"
WHERE typeof(amount) = 'real' AND abs(amount * 100 - round(amount * 100)) > 0.001;

.print ''
.print 'Clean-row cents per wallet'
SELECT walletId, SUM(CAST(round(amount * 100) AS INTEGER)) AS cents, COUNT(*)
FROM "transaction"
WHERE typeof(amount) = 'real' AND abs(amount * 100 - round(amount * 100)) < 0.001
GROUP BY walletId;
