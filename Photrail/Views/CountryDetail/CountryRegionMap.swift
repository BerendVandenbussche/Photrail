import SwiftUI
import CoreLocation

/// A country's regions, or a continent's countries, as shapes to draw on a flat map.
///
/// For a country, points are degrees, with longitude narrowed to look right at its latitude and
/// y pointing down, and nothing is drawn around it. For a continent, see `ContinentFrame`.
struct CountryMapDrawing: Sendable {
    struct Part: Identifiable, Sendable {
        /// The region's number within the country, or the country's place in the page's list.
        let id: Int
        let path: Path
        let center: CGPoint
    }

    /// All regions, visited or not.
    let land: Path
    /// Land around a continent that isn't part of it, drawn fainter.
    let surroundings: Path
    let visited: [Part]
    /// Places to number, from 1.
    let pins: [CGPoint]
    /// Whether a shape inside another one is a hole in it. On a continent it's another country,
    /// such as Lesotho, and just as much land.
    let hasHoles: Bool
    /// The parts of the country that are shown one at a time, largest first: the mainland with
    /// the islands near it, then what lies far away. One frame around all of France would have
    /// to fit Réunion too, and leave the mainland tiny.
    private let frames: [CGRect]

    init(land: Path, surroundings: Path, visited: [Part], frame: CGRect, pins: [CGPoint]) {
        self.land = land
        self.surroundings = surroundings
        self.visited = visited
        self.pins = pins
        hasHoles = false
        frames = [frame]
    }

    init?(outlines: [VisitedRegionBuilder.Shape], visited regions: [VisitedRegionBuilder.Region]) {
        // Longitude is narrowed for the latitude where most of the land is.
        var weightedLatitude = 0.0, totalWeight = 0.0
        for shape in outlines {
            let latitudes = shape.outer.map(\.latitude), longitudes = shape.outer.map(\.longitude)
            guard let south = latitudes.min(), let north = latitudes.max(),
                  let west = longitudes.min(), let east = longitudes.max() else { continue }
            let middle = (south + north) / 2
            let weight = (north - south) * (east - west) * cos(middle * .pi / 180)
            weightedLatitude += middle * weight
            totalWeight += weight
        }
        guard totalWeight > 0 else { return nil }
        let lonScale = max(cos(weightedLatitude / totalWeight * .pi / 180), 0.1)

        func drawn(_ shape: VisitedRegionBuilder.Shape) -> Path {
            Path { path in
                for ring in [shape.outer] + shape.holes {
                    path.addLines(ring.map { CGPoint(x: $0.longitude * lonScale, y: -$0.latitude) })
                    path.closeSubpath()
                }
            }
        }

        let shapes = outlines.map { drawn($0) }
        land = Self.joined(shapes)
        surroundings = Path()
        pins = []
        hasHoles = true
        frames = Self.groups(of: shapes.map(\.boundingRect))
        visited = regions.compactMap { region in
            let parts = region.shapes.map { drawn($0) }
            guard let main = parts.map(\.boundingRect).max(by: { Self.area($0) < Self.area($1) }) else { return nil }
            return Part(id: region.number, path: Self.joined(parts), center: CGPoint(x: main.midX, y: main.midY))
        }
    }

    private static func joined(_ paths: [Path]) -> Path {
        var result = Path()
        for path in paths { result.addPath(path) }
        return result
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }

    /// One frame around each group of shapes that lie close together, by how much land is in it.
    private static func groups(of boxes: [CGRect]) -> [CGRect] {
        var remaining = boxes.sorted { area($0) > area($1) }
        var groups: [(frame: CGRect, land: CGFloat)] = []
        while !remaining.isEmpty {
            let seed = remaining.removeFirst()
            var group = (frame: seed, land: area(seed))
            while true {
                let reach = max(max(group.frame.width, group.frame.height) * 0.08, 1.5)
                let around = group.frame.insetBy(dx: -reach, dy: -reach)
                let near = remaining.filter { around.intersects($0) }
                if near.isEmpty { break }
                remaining.removeAll { around.intersects($0) }
                for box in near {
                    group.frame = group.frame.union(box)
                    group.land += area(box)
                }
            }
            groups.append(group)
        }
        return groups.sorted { $0.land > $1.land }.map(\.frame)
    }

    /// Width divided by height, kept within what looks good on the page.
    var aspectRatio: CGFloat {
        guard let main = frames.first, main.height > 0 else { return 1 }
        return min(max(main.width / main.height, 0.9), 1.6)
    }

    /// Fits the part of the country with `region` in a view, with some room around it.
    func transform(showing region: Int?, in size: CGSize, padding: CGFloat = 16) -> CGAffineTransform {
        let center = visited.first { $0.id == region }?.center
        let frame = frames.first { box in center.map { box.contains($0) } ?? true } ?? frames.first ?? .zero
        guard frame.width > 0, frame.height > 0 else { return .identity }
        let scale = max(min((size.width - padding * 2) / frame.width, (size.height - padding * 2) / frame.height), 0.001)
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                 tx: size.width / 2 - frame.midX * scale,
                                 ty: size.height / 2 - frame.midY * scale)
    }

    /// The visited region at a point in the view. A tap just next to a small one counts too.
    func region(at location: CGPoint, transform: CGAffineTransform, slack: CGFloat = 24) -> Int? {
        let point = location.applying(transform.inverted())
        // The last one is drawn on top, which matters for a country inside another one.
        if let hit = visited.last(where: { $0.path.contains(point, eoFill: hasHoles) }) { return hit.id }
        return visited
            .map { part -> (id: Int, distance: CGFloat) in
                let center = part.center.applying(transform)
                return (part.id, hypot(center.x - location.x, center.y - location.y))
            }
            .filter { $0.distance <= slack }
            .min { $0.distance < $1.distance }?
            .id
    }
}

/// The drawing with the visited regions coloured and one of them highlighted. Tapping a
/// visited region selects it; the buttons below the map on the country page do the same.
struct CountryRegionMap: View {
    let drawing: CountryMapDrawing
    @Binding var selection: Int?
    var label: LocalizedStringKey = "Map of the regions you visited"

    private static let sea = Color(light: 0xDDEAF0, dark: 0x16242C)
    private static let land = Color(light: 0xFAFAF7, dark: 0x34373A)
    private static let surroundings = Color(light: 0xE6EAE6, dark: 0x22292D)
    private static let border = Color(light: 0xC3C8C6, dark: 0x565B5F)
    private static let visitedBorder = Color(light: 0xFFFFFF, dark: 0x16242C)

    var body: some View {
        GeometryReader { geometry in
            let transform = drawing.transform(showing: selection, in: geometry.size)
            let fillStyle = FillStyle(eoFill: drawing.hasHoles)
            Canvas { context, _ in
                context.fill(drawing.surroundings.applying(transform), with: .color(Self.surroundings))
                let land = drawing.land.applying(transform)
                context.fill(land, with: .color(Self.land), style: fillStyle)
                context.stroke(land, with: .color(Self.border), lineWidth: 0.7)
                for part in drawing.visited {
                    let path = part.path.applying(transform)
                    context.fill(path, with: .color(part.id == selection ? StoryColor.route : StoryColor.visited),
                                 style: fillStyle)
                    context.stroke(path, with: .color(Self.visitedBorder), lineWidth: 1.2)
                }
                for (index, pin) in drawing.pins.enumerated() {
                    let point = pin.applying(transform)
                    let circle = Path(ellipseIn: CGRect(x: point.x - 13, y: point.y - 13, width: 26, height: 26))
                    context.fill(circle, with: .color(StoryColor.pin))
                    context.stroke(circle, with: .color(.white), lineWidth: 2.5)
                    context.draw(Text(verbatim: "\(index + 1)")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white), at: point)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard let region = drawing.region(at: location, transform: transform), region != selection else { return }
                Haptics.selection()
                selection = region
            }
        }
        .background(Self.sea)
        .aspectRatio(drawing.aspectRatio, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text(label))
    }
}

extension Color {
    /// A colour for light and one for dark appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
