/* In the new file, on line 1, I'll create the ContestedRowPolicy enum. It's CaseIterable, so the test can loop over all three cases. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* On lines 2 to 4, I'll add one case for each option, in the order I'll compare them. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
