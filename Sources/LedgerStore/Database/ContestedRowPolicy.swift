/* In this new file, I'll create the ContestedRowPolicy enum. 
I'll make it CaseIterable, so a test can loop over every policy instead of me picking one. */
public enum ContestedRowPolicy: CaseIterable, Sendable {
    /* I'll add the three options for the six three-decimal rows. 
    Quarantine moves them aside, and the other two round them in different ways. */
    case quarantine
    case roundHalfEven
    case roundHalfAwayFromZero
}
