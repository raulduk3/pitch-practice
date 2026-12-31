import Foundation

public enum Cents {
    public static func between(_ hz: Double, and reference: Double) -> Double {
        1200 * log2(hz / reference)
    }
}
