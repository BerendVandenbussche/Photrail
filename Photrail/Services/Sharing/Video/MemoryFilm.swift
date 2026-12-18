import CoreLocation
import MapKit
import Photos
import SwiftUI

/// The shot list for an "On this day" film: the years rolling back, the day's route on a
/// real map, the day's moments dropping in as prints, and the still memory card to close.
/// Built like `TripFilm`: scenes overlap by `overlap` seconds and cross-dissolve.
struct MemoryFilm {

    enum Scene: Hashable { case open, route, prints, endCard }

    struct Cue {
        let scene: Scene
        let start: Double
        let duration: Double
        var end: Double { start + duration }
    }

    private static let overlap = 0.4
    static let endCardDuration = 4.0
    static let endCardAssemble = 1.8

    let cues: [Cue]
    let duration: Double

    init(day: MemoryDay, assets: MemoryFilmAssets) {
        var cues: [Cue] = []
        var t = 0.0
        func add(_ scene: Scene, _ seconds: Double) {
            cues.append(Cue(scene: scene, start: t, duration: seconds))
            t += seconds - Self.overlap
        }
        add(.open, 3.6)
        if !day.route.isEmpty { add(.route, 3.8) }
        // Each print gets about 0.7 s to land, plus a beat to look at the pile.
        if !assets.prints.isEmpty { add(.prints, 1.6 + Double(assets.prints.count) * 0.7) }
        add(.endCard, Self.endCardDuration)
        self.cues = cues
        self.duration = cues.last?.end ?? 1
    }

    /// A scene's own 0…1 and its dissolve opacity at a global progress; nil while off screen.
    func stage(_ scene: Scene, at progress: Double) -> (local: Double, opacity: Double)? {
        guard let index = cues.firstIndex(where: { $0.scene == scene }) else { return nil }
        let cue = cues[index]
        let t = progress * duration
        guard t >= cue.start, t <= cue.end else { return nil }
        let local = min(max((t - cue.start) / cue.duration, 0), 1)
        let fadeIn = index == 0 ? 1 : min(1, (t - cue.start) / Self.overlap)
        let fadeOut = index == cues.count - 1 ? 1 : min(1, (cue.end - t) / Self.overlap)
        return (local, max(0, min(fadeIn, fadeOut)))
    }
}

// MARK: - Assets

/// Everything the film shows, loaded before it plays: nothing is fetched while rendering.
struct MemoryFilmAssets {
    struct Print {
        let image: UIImage
        let date: Date
    }

    var cover: UIImage?
    /// The day's best photos, oldest first.
    var prints: [Print] = []
    var map: MapShot?
    /// The route as drawn: the day's points, thinned to what the map can show.
    var route: [CLLocationCoordinate2D] = []

    static let empty = MemoryFilmAssets()
    static let maxPrints = 5
    /// Photos Vision looks at when picking the best ones: enough to find the good ones on a
    /// busy day, few enough that it takes seconds, not minutes.
    static let maxCandidates = 36
    static let mapSize = CGSize(width: 360, height: 640)

    @MainActor
    static func load(for day: MemoryDay) async -> MemoryFilmAssets {
        var assets = MemoryFilmAssets()
        let ids = day.memory.photoIDs
        let candidates = ids.count > maxCandidates
            ? (0..<maxCandidates).map { ids[Int(Double($0) * Double(ids.count - 1) / Double(maxCandidates - 1))] }
            : ids
        var best = await PhotoCurator().bestPhotos(candidateIDs: candidates, category: nil,
                                                   limit: maxPrints + 1, minSpacing: 20 * 60)
        if best.isEmpty { best = Array(ids.prefix(maxPrints + 1)) }

        // The cover the card and the day page show, so the film opens where they left off.
        assets.cover = await image(MemoryCoverStore.coverID(for: day.memory) ?? best.first,
                                   size: CGSize(width: 1080, height: 1920))

        var prints: [Print] = []
        for id in best.prefix(maxPrints) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                  let image = await image(id, size: CGSize(width: 600, height: 600)) else { continue }
            prints.append(Print(image: image, date: asset.creationDate ?? day.start))
        }
        assets.prints = prints.sorted { $0.date < $1.date }

        assets.route = thinned(day.route, to: 30)
        if !assets.route.isEmpty {
            assets.map = await MapShotLoader.shot(
                region: MapShotLoader.region(fitting: assets.route, padding: 0.35, minimumMeters: 4_000),
                size: mapSize, markers: assets.route, scale: 3)
        }
        return assets
    }

    /// Evenly spaced points, always keeping the first and last.
    static func thinned(_ points: [CLLocationCoordinate2D], to limit: Int) -> [CLLocationCoordinate2D] {
        guard points.count > limit, limit > 1 else { return points }
        return (0..<limit).map { points[Int(Double($0) * Double(points.count - 1) / Double(limit - 1))] }
    }

    private static func image(_ id: String?, size: CGSize) async -> UIImage? {
        guard let id,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            options.resizeMode = .exact
            PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: .aspectFill, options: options
            ) { image, _ in continuation.resume(returning: image) }
        }
    }
}

// MARK: - The film

/// An "On this day" memory as a ~15-second vertical film. A pure function of `progress`,
/// like every exportable card (see `ShareVideoRenderer`), so the preview and the `.mp4` match.
/// English, like every share card.
struct MemoryFilmView: View {
    let day: MemoryDay
    let assets: MemoryFilmAssets
    let film: MemoryFilm
    /// 0…1 across the whole film.
    let progress: Double

    static let canvasSize = CGSize(width: 360, height: 640)

    private static let top = Color(red: 0.10, green: 0.07, blue: 0.22)
    private static let bottom = Color(red: 0.36, green: 0.14, blue: 0.40)
    /// Warm, like late sun on an old print.
    private let accent = Color(red: 1.0, green: 0.74, blue: 0.42)

    private var W: CGFloat { Self.canvasSize.width }
    private var H: CGFloat { Self.canvasSize.height }
    private var memory: Memory { day.memory }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Self.top, Self.bottom], startPoint: .top, endPoint: .bottom)
            scene(.open) { openScene(at: $0) }
            scene(.route) { routeScene(at: $0) }
            scene(.prints) { printsScene(at: $0) }
            scene(.endCard) { endCardScene(at: $0) }
            watermark
        }
        .frame(width: W, height: H)
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func scene<Content: View>(_ scene: MemoryFilm.Scene,
                                      @ViewBuilder content: (Double) -> Content) -> some View {
        if let stage = film.stage(scene, at: progress) {
            content(stage.local)
                .frame(width: W, height: H)
                .opacity(stage.opacity)
        }
    }

    @ViewBuilder
    private var watermark: some View {
        if film.stage(.endCard, at: progress) == nil {
            VStack {
                Spacer()
                HStack(spacing: 5) {
                    LogoMark(color: .white.opacity(0.85)).frame(width: 12, height: 12)
                    Text("PHOTRAIL")
                        .font(.system(size: 10, weight: .bold)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.bottom, 22)
            }
            .opacity(Ramp(0.02, 0.06).value(at: progress))
        }
    }

    // MARK: 1. The years roll back

    /// The cover drifts in while the year counts back from today's to the memory's — the
    /// moment the film "travels" — and lands on the date.
    private func openScene(at local: Double) -> some View {
        let currentYear = memory.year + memory.yearsAgo
        let roll = Ramp(0.16, 0.62, easing: .easeInOut).value(at: local)
        let shownYear = currentYear - Int((Double(memory.yearsAgo) * roll).rounded())
        let landed = Ramp(0.60, 0.80, easing: .spring)

        return ZStack {
            if let cover = assets.cover {
                Image(uiImage: cover)
                    .resizable().scaledToFill()
                    .frame(width: W, height: H)
                    .scaleEffect(Ramp(0, 1, easing: .linear).interpolate(1.22, 1.04, at: local))
                    // Out of focus while the years roll, sharp when they land.
                    .blur(radius: Ramp(0.50, 0.80).interpolate(14, 0, at: local))
                    .clipped()
                Color.black.opacity(Ramp(0.5, 0.85).interpolate(0.55, 0.38, at: local))
            }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)

            VStack(spacing: 14) {
                Spacer()
                Text("ON THIS DAY")
                    .font(.system(size: 12, weight: .heavy)).tracking(2.4)
                    .foregroundStyle(Self.top)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(accent))
                    .opacity(Ramp(0.02, 0.14).value(at: local))
                    .offset(y: Ramp(0.02, 0.18).interpolate(10, 0, at: local))

                Text(String(shownYear))
                    .font(.system(size: 104, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                    .scaleEffect(landed.interpolate(1.0, 1.08, at: local) - Ramp(0.80, 1.0).interpolate(0, 0.08, at: local))
                    .opacity(Ramp(0.06, 0.20).value(at: local))

                Text(dayAndMonth)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .opacity(Ramp(0.62, 0.76).value(at: local))
                    .offset(y: Ramp(0.62, 0.82, easing: .spring).interpolate(16, 0, at: local))
                Text(yearsAgoText.uppercased())
                    .font(.system(size: 13, weight: .bold)).tracking(2.0)
                    .foregroundStyle(accent)
                    .opacity(Ramp(0.70, 0.84).value(at: local))
                Spacer().frame(height: 120)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: 2. Where the day went

    private func routeScene(at local: Double) -> some View {
        let drawn = Ramp(0.14, 0.80, easing: .easeInOut).value(at: local)
        return ZStack {
            ZStack {
                MapLayer(shot: assets.map, coordinates: assets.route, outline: [],
                         size: Self.canvasSize, drawn: drawn, lineWidth: 3,
                         lineColor: accent, accent: accent, pinSize: 9)
                Color.black.opacity(0.22)
                LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: W, height: H)

            VStack(alignment: .leading, spacing: 10) {
                Spacer()
                Text(routeEyebrow.uppercased())
                    .font(.system(size: 13, weight: .bold)).tracking(1.8)
                    .foregroundStyle(accent)
                    .opacity(Ramp(0.04, 0.18).value(at: local))
                    .offset(y: Ramp(0.04, 0.18).interpolate(10, 0, at: local))
                Text("\(memory.flag) \(day.routeTitle)")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(3).minimumScaleFactor(0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(Ramp(0.10, 0.28).value(at: local))
                    .offset(y: Ramp(0.10, 0.40, easing: .spring).interpolate(20, 0, at: local))
                if let facts = routeFacts {
                    Text(facts)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .opacity(Ramp(0.36, 0.52).value(at: local))
                }
                Spacer().frame(height: 84)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32)
        }
    }

    // MARK: 3. The day, in prints

    /// The day's best photos land one by one as prints on a pile, each stamped with the time it
    /// was taken — the day replaying in order.
    private func printsScene(at local: Double) -> some View {
        let prints = assets.prints
        let count = max(prints.count, 1)
        // Landings spread over the first 80% of the scene; the rest is the finished pile.
        let slot = 0.8 / Double(count)
        let angles: [Double] = [-7, 5, -3, 8, -5]
        let offsets: [CGSize] = [CGSize(width: -18, height: -26), CGSize(width: 22, height: -6),
                                 CGSize(width: -10, height: 16), CGSize(width: 16, height: 30),
                                 CGSize(width: 0, height: 4)]

        return ZStack {
            if let cover = assets.cover {
                Image(uiImage: cover)
                    .resizable().scaledToFill()
                    .frame(width: W, height: H)
                    .blur(radius: 22)
                    .clipped()
                Color.black.opacity(0.5)
            }

            VStack {
                Text("THE DAY, IN MOMENTS")
                    .font(.system(size: 12, weight: .bold)).tracking(1.8)
                    .foregroundStyle(accent)
                    .padding(.top, 70)
                    .opacity(Ramp(0.02, 0.12).value(at: local))
                Spacer()
            }

            ForEach(Array(prints.enumerated()), id: \.offset) { index, print in
                let land = Ramp(Double(index) * slot, Double(index) * slot + slot * 1.1, easing: .spring)
                let shown = Ramp(Double(index) * slot, Double(index) * slot + 0.04).value(at: local)
                let angle = angles[index % angles.count]
                let offset = offsets[index % offsets.count]
                printCard(print)
                    .rotationEffect(.degrees(land.interpolate(angle * 2.2, angle, at: local)))
                    .scaleEffect(land.interpolate(1.35, 1.0, at: local))
                    .offset(x: offset.width,
                            y: offset.height + land.interpolate(-60, 0, at: local))
                    .opacity(shown)
                    // Earlier prints sink back a little as later ones land on them.
                    .brightness(-0.12 * Double(prints.count - 1 - index)
                                * Ramp(Double(index + 1) * slot, Double(index + 1) * slot + slot).value(at: local))
            }
            .offset(y: 10)
        }
    }

    private func printCard(_ print: MemoryFilmAssets.Print) -> some View {
        let part = MemoryDay.Moment.Part.of(hour: Calendar.current.component(.hour, from: print.date))
        return VStack(spacing: 0) {
            Image(uiImage: print.image)
                .resizable().scaledToFill()
                .frame(width: 220, height: 220)
                .clipped()
            HStack(alignment: .firstTextBaseline) {
                Text(time(print.date))
                    .font(.system(size: 20, weight: .black, design: .rounded).monospacedDigit())
                Spacer()
                Text(part.englishTitle.uppercased())
                    .font(.system(size: 10, weight: .bold)).tracking(1.4)
                    .foregroundStyle(.black.opacity(0.5))
            }
            .foregroundStyle(.black.opacity(0.82))
            .padding(.horizontal, 4)
            .frame(height: 44)
        }
        .padding(10)
        .padding(.bottom, 2)
        .background(Color(red: 0.98, green: 0.97, blue: 0.94))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    }

    // MARK: 4. The memory card

    /// Closes on the exact still card "Share image" exports.
    private func endCardScene(at local: Double) -> some View {
        let assemble = MemoryFilm.endCardAssemble / MemoryFilm.endCardDuration
        let t = min(local / assemble, 1)
        return MemoryShareCardView(memory: memory, cover: assets.cover)
            .opacity(Ramp(0, 0.35).value(at: t))
            .scaleEffect(Ramp(0, 0.6, easing: .spring).interpolate(1.06, 1.0, at: t))
    }

    // MARK: - Text

    private var dayAndMonth: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        return formatter.string(from: memory.date)
    }

    private var yearsAgoText: String {
        memory.yearsAgo == 1 ? "1 year ago today" : "\(memory.yearsAgo) years ago today"
    }

    private var routeEyebrow: String {
        let country = Locale(identifier: "en_US").localizedString(forRegionCode: memory.countryCode) ?? memory.country
        if day.isFirstDayInCountry { return "First day ever in \(country)" }
        if let n = day.dayNumber, let total = day.tripDays, total > 1 { return "Day \(n) of \(total) · \(country)" }
        return country
    }

    private var routeFacts: String? {
        var parts: [String] = []
        if day.distanceKm >= 1 { parts.append("\(Int(day.distanceKm.rounded()).formatted()) km on the move") }
        if let steps = day.steps { parts.append("\(steps.formatted()) steps") }
        if parts.count < 2, let home = day.distanceFromHomeKm, home >= 100 {
            parts.append("\(Int(home.rounded()).formatted()) km from home")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
