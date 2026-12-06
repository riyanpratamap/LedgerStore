/* Here are three ways to handle the six contested rows. The test results will decide which one we use */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}