/* I'm creating ContestedRowPolicy in the Database folder. It lists three ways to treat the six contested rows, so the tests can compare them instead of me guessing */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
