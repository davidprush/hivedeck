import Foundation

/// Small published Apple Silicon unified memory bandwidth lookup table (GB/s),
/// keyed by normalized chip name. Unknown chips return nil and fall back to catalog ranges.
public enum ChipBandwidthTable {
    public struct ChipSpec: Equatable, Sendable {
        public let canonicalName: String
        public let memoryBandwidthGBs: Double

        public init(canonicalName: String, memoryBandwidthGBs: Double) {
            self.canonicalName = canonicalName
            self.memoryBandwidthGBs = memoryBandwidthGBs
        }
    }

    /// Lookup published Apple Silicon memory bandwidth in GB/s from a detected chip string.
    public static func lookup(chipName: String) -> ChipSpec? {
        let lower = chipName.lowercased()
            .replacingOccurrences(of: "apple", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Match most-specific tier variants first (Ultra > Max > Pro > Base)
        let table: [(needle: String, canonical: String, gbs: Double)] = [
            ("m5 ultra", "Apple M5 Ultra", 800),
            ("m5 max", "Apple M5 Max", 546),
            ("m5 pro", "Apple M5 Pro", 273),
            ("m5", "Apple M5", 153),

            ("m4 ultra", "Apple M4 Ultra", 800),
            ("m4 max", "Apple M4 Max", 546),
            ("m4 pro", "Apple M4 Pro", 273),
            ("m4", "Apple M4", 120),

            ("m3 ultra", "Apple M3 Ultra", 800),
            ("m3 max", "Apple M3 Max", 400),
            ("m3 pro", "Apple M3 Pro", 150),
            ("m3", "Apple M3", 100),

            ("m2 ultra", "Apple M2 Ultra", 800),
            ("m2 max", "Apple M2 Max", 400),
            ("m2 pro", "Apple M2 Pro", 200),
            ("m2", "Apple M2", 100),

            ("m1 ultra", "Apple M1 Ultra", 800),
            ("m1 max", "Apple M1 Max", 400),
            ("m1 pro", "Apple M1 Pro", 200),
            ("m1", "Apple M1", 68.25)
        ]

        for entry in table {
            if lower.contains(entry.needle) {
                return ChipSpec(canonicalName: entry.canonical, memoryBandwidthGBs: entry.gbs)
            }
        }
        return nil
    }
}
