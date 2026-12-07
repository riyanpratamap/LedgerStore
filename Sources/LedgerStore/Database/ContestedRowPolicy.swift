/* I'll create a ContestedRowPolicy enum to list the ways to handle contested rows, since the tests should pick the policy, not me. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* I'll add three cases, quarantine, roundHalfEven, and roundHalfAwayFromZero, since those are the three real options. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
