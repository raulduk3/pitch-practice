/// The distance from a target note in cents that counts as correct.
public enum Tolerance {
    public static let range = 5...100
    public static let step = 5
    public static let standard = Int(NoteScorer.defaultToleranceCents)

    public static func clamped(_ cents: Int) -> Int {
        min(max(cents, range.lowerBound), range.upperBound)
    }
}
