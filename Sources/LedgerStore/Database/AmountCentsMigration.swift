import GRDB

enum AmountCentsMigration {
    static func cents(_ amount: Double, _ rule: FloatingPointRoundingRule) -> Int64 {
        Int64(((amount * 1000).rounded() / 10).rounded(rule))
    }

}
