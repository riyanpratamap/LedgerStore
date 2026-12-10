/* In the new file, I'll create the ContestedRowPolicy enum. It's CaseIterable and Sendable, so the test can loop over all three cases. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* Inside the enum, I'll add one case for each option, in the order I'll compare them. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
