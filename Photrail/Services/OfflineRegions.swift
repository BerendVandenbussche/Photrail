import Foundation

/// The areas the "visited areas" map fills in, from the bundled `regions.tsv`: each country's
/// own regions (provinces, states, departments), with very large ones cut into several areas.
/// `Tools/build_regions.py` makes the file and describes its format.
///
/// Lines are only parsed for the countries asked for, once each. What the regions are called
/// is in `regionnames.tsv`, made by the same script.
actor OfflineRegions {

    /// A point in thousandths of a degree. Whole numbers, so borders shared by two areas match
    /// exactly and `VisitedRegionBuilder` can join them.
    struct Vertex: Hashable, Sendable {
        let x, y: Int32
    }

    /// What one visited place fills: a whole region, or a part of a large one.
    struct Area: Sendable {
        /// The region it belongs to, numbered within its country.
        let region: Int
        /// Outer rings counter-clockwise, holes clockwise. The first point isn't repeated.
        let rings: [[Vertex]]
    }

    private var lines: [String: [Substring]] = [:]
    private var parsed: [String: [Area]] = [:]
    private var loaded = false
    private var names: [String: [Int: String]]?

    /// The areas of each requested country. Codes the dataset doesn't have are left out.
    func areas(for codes: [String]) -> [String: [Area]] {
        loadIfNeeded()
        var result: [String: [Area]] = [:]
        for code in Set(codes) {
            if let known = parsed[code] {
                result[code] = known
            } else if let found = lines.removeValue(forKey: code) {
                let areas = found.compactMap(Self.parse)
                parsed[code] = areas
                result[code] = areas
            }
        }
        return result
    }

    /// What a country's regions are called in the app's language, by region number.
    func names(for code: String) -> [Int: String] {
        if names == nil { names = Self.loadNames() }
        return names?[code] ?? [:]
    }

    /// Columns: country code, region number, English name, Dutch name.
    private static func loadNames() -> [String: [Int: String]] {
        guard let url = Bundle.main.url(forResource: "regionnames", withExtension: "tsv"),
              let data = try? Data(contentsOf: url) else { return [:] }
        let isDutch = Bundle.main.preferredLocalizations.first?.hasPrefix("nl") == true
        var result: [String: [Int: String]] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let columns = line.split(separator: "\t")
            guard columns.count == 4, let number = Int(columns[1]) else { continue }
            result[String(columns[0]), default: [:]][number] = String(columns[isDutch ? 3 : 2])
        }
        return result
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = Bundle.main.url(forResource: "regions", withExtension: "tsv"),
              let data = try? Data(contentsOf: url) else { return }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n") {
            lines[String(line.prefix { $0 != "\t" }), default: []].append(line)
        }
    }

    /// One line: country code, region number and rings, each "x y dx dy dx dy …".
    static func parse(_ line: Substring) -> Area? {
        let columns = line.split(separator: "\t")
        guard columns.count == 3, let region = Int(columns[1]) else { return nil }
        let rings = columns[2].split(separator: "|").compactMap { text -> [Vertex]? in
            let values = text.split(separator: " ").compactMap { Int32($0) }
            guard values.count >= 6, values.count.isMultiple(of: 2) else { return nil }
            var x: Int32 = 0, y: Int32 = 0
            return stride(from: 0, to: values.count, by: 2).map { i in
                x += values[i]
                y += values[i + 1]
                return Vertex(x: x, y: y)
            }
        }
        return rings.isEmpty ? nil : Area(region: region, rings: rings)
    }
}
