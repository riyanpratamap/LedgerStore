/* In this new file, I'll create the ContestedRowPolicy enum. 
I'll make it CaseIterable, so the test can loop over all three cases. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* I'll add one case for each option, in the order I'll compare them. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
