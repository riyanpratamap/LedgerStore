/* I'm typing a public enum called ContestedRowPolicy. It's CaseIterable, so the tests can loop over every case, and Sendable. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* It has three cases. quarantine, roundHalfEven, and roundHalfAwayFromZero. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
