import SwiftUI
import MapKit
import Photos

/// An "On this day" memory as a day to relive: a big cover with the years-ago line and the
/// film, what made the day, where it went on a map, and its morning, afternoon and evening.
struct MemoryDayView: View {
    let memory: Memory

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM

    @State private var day: MemoryDay?
    @State private var cover: UIImage?
    /// Which photo `cover` is, so a better pick cross-fades in instead of popping.
    @State private var coverID: String?
    @State private var appeared = false
    @State private var showFilm = false
    @State private var postcardRequest: AppViewModel.PostcardRequest?
    @State private var selected: IdentifiedPhoto?
    @State private var heroScroll = ScrollOffset()
    /// The cover only stretches on a pull once the sheet has finished zooming open.
    @State private var heroSettled = false
    @Namespace private var zoom

    private struct IdentifiedPhoto: Identifiable { let id: String }

    private static let heroHeight: CGFloat = 470
    /// Warm, like the film: late sun on an old print.
    static let accent = Color(red: 1.0, green: 0.62, blue: 0.30)

    private var trip: Trip? { appVM.trip(for: memory) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    hero
                    if let day {
                        facts(day)
                        if !day.route.isEmpty { routeSection(day) }
                        if !day.moments.isEmpty { momentsSection(day) }
                        if let trip { tripSection(trip) }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
                .padding(.bottom, 30)
            }
            .trackScrollOffset(heroScroll)
            .ignoresSafeArea(edges: .top)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showFilm = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(Text("Share"))
                    .disabled(day == nil)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task { await load() }
            .task {
                try? await Task.sleep(for: .milliseconds(700))
                heroSettled = true
            }
            .sheet(isPresented: $showFilm) {
                if let day { MemoryFilmSheet(day: day) }
            }
            .sheet(item: $postcardRequest) { PostcardView(request: $0) }
            .fullScreenCover(item: $selected) {
                FullScreenPhotoView(assetIDs: memory.photoIDs, startID: $0.id, zoomNamespace: zoom)
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.10, green: 0.07, blue: 0.22),
                                        Color(red: 0.36, green: 0.14, blue: 0.40)],
                               startPoint: .top, endPoint: .bottom)
                if let cover {
                    // In an overlay on a sized frame: a landscape photo filling the hero would
                    // otherwise widen the whole page and push everything off to the left.
                    Color.clear
                        .frame(height: Self.heroHeight)
                        .overlay { Image(uiImage: cover).resizable().scaledToFill() }
                        .clipped()
                        .id(coverID)
                        .transition(.opacity)
                } else {
                    Text(memory.flag).font(.system(size: 90)).opacity(0.3)
                }
                LinearGradient(colors: [.black.opacity(0.35), .clear, .clear, .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.heroHeight)
            .clipped()
            .parallaxHero(heroScroll, height: Self.heroHeight, isEnabled: heroSettled)

            VStack(alignment: .leading, spacing: 10) {
                Text(yearsAgoToday.uppercased())
                    .font(.system(size: 12, weight: .heavy)).tracking(1.8)
                    .foregroundStyle(Color(red: 0.10, green: 0.07, blue: 0.22))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Capsule().fill(Self.accent))
                    .offset(y: appeared ? 0 : 12)
                    .opacity(appeared ? 1 : 0)

                Text("\(memory.flag) \(memory.placeText)")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    .offset(y: appeared ? 0 : 22)
                    .opacity(appeared ? 1 : 0)

                Text(longDate)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .opacity(appeared ? 1 : 0)

                Button { showFilm = true } label: {
                    Label("Watch the film", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .disabled(day == nil)
                .padding(.top, 6)
                .scaleEffect(appeared ? 1 : 0.9)
                .opacity(appeared ? 1 : 0)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .scrollFade(heroScroll, distance: 260)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.heroHeight)
        .mask(Rectangle().padding(.top, -1000))
        .animation(.easeInOut(duration: 0.6), value: coverID)
    }

    // MARK: - Facts

    private struct Fact: Identifiable {
        let id: String
        let symbol: String
        let value: String
        let label: LocalizedStringKey
        var highlight = false
    }

    private func facts(_ day: MemoryDay) -> some View {
        var facts: [Fact] = []
        if day.isFirstDayInCountry {
            facts.append(Fact(id: "first", symbol: "sparkles", value: memory.flag,
                              label: "First day ever here", highlight: true))
        }
        if let n = day.dayNumber, let total = day.tripDays, total > 1 {
            facts.append(Fact(id: "day", symbol: "calendar", value: "\(n)/\(total)", label: "Day of the trip"))
        }
        facts.append(Fact(id: "photos", symbol: "camera.fill", value: memory.photoCount.formatted(),
                          label: "Photos"))
        if day.distanceKm >= 1 {
            facts.append(Fact(id: "km", symbol: "point.topleft.down.to.point.bottomright.curvepath.fill",
                              value: "\(Int(day.distanceKm.rounded()).formatted()) km", label: "On the move"))
        }
        if let steps = day.steps {
            facts.append(Fact(id: "steps", symbol: "shoeprints.fill", value: steps.formatted(), label: "Steps"))
        }
        if let home = day.distanceFromHomeKm, home >= 50 {
            facts.append(Fact(id: "home", symbol: "house.fill",
                              value: "\(Int(home.rounded()).formatted()) km", label: "From home"))
        }
        if day.end.timeIntervalSince(day.start) >= 3600 {
            facts.append(Fact(id: "time", symbol: "clock.fill",
                              value: "\(time(day.start))–\(time(day.end))", label: "First to last photo"))
        }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: fact.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(fact.highlight ? .white : Self.accent)
                        Text(fact.value)
                            .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(fact.highlight ? .white : .primary)
                            .lineLimit(1)
                        Text(fact.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(fact.highlight ? .white.opacity(0.85) : .secondary)
                            .lineLimit(1)
                    }
                    .padding(14)
                    .frame(minWidth: 108, alignment: .leading)
                    .background {
                        if fact.highlight {
                            RoundedRectangle(cornerRadius: AppCard.chipRadius, style: .continuous)
                                .fill(LinearGradient(colors: [Self.accent, Color(red: 0.92, green: 0.35, blue: 0.45)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                        } else {
                            RoundedRectangle(cornerRadius: AppCard.chipRadius, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        }
                    }
                    .offset(y: appeared ? 0 : 16)
                    .opacity(appeared ? 1 : 0)
                    .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.15 + Double(index) * 0.05),
                               value: appeared)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollClipDisabled()
    }

    // MARK: - Route

    private func routeSection(_ day: MemoryDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Where the day went", systemImage: "map")
                .padding(.horizontal, 20)
            MemoryRouteMap(route: day.route, accent: Self.accent)
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if day.cities.count > 1 {
                        Text(day.cities.prefix(4).joined(separator: " → "))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                            // Clear of the Apple Maps logo in the corner.
                            .padding(.leading, 12).padding(.bottom, 34)
                    }
                }
                .padding(.horizontal, 20)
        }
    }

    // MARK: - Moments

    private func momentsSection(_ day: MemoryDay) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionHeader(title: "The day, in moments", systemImage: "clock.arrow.circlepath")
                .padding(.horizontal, 20)
            ForEach(day.moments) { moment in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: moment.part.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(color(for: moment.part).gradient))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(moment.part.title).font(.headline)
                            Text(momentSubtitle(moment))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(L.photos(moment.photoIDs.count))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(moment.photoIDs, id: \.self) { id in
                                Button { selected = IdentifiedPhoto(id: id) } label: {
                                    MemoryPhotoTile(assetID: id)
                                        .frame(width: 150, height: 200)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .zoomSource(id: id, in: zoom)
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }

    private func color(for part: MemoryDay.Moment.Part) -> Color {
        switch part {
        case .morning:   return .orange
        case .afternoon: return Color(red: 0.95, green: 0.72, blue: 0.10)
        case .evening:   return .pink
        case .night:     return .indigo
        }
    }

    private func momentSubtitle(_ moment: MemoryDay.Moment) -> String {
        let times = moment.end.timeIntervalSince(moment.start) >= 60
            ? "\(time(moment.start))–\(time(moment.end))"
            : time(moment.start)
        guard !moment.cities.isEmpty else { return times }
        return "\(times) · \(moment.cities.prefix(3).joined(separator: ", "))"
    }

    // MARK: - Trip

    private func tripSection(_ trip: Trip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Part of a trip", systemImage: "suitcase.fill")
                .padding(.horizontal, 20)
            NavigationLink { TripDetailView(trip: trip) } label: {
                HStack(spacing: 12) {
                    Text(trip.isMultiCountry ? trip.flagsLine : trip.flag)
                        .font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.displayName).font(.headline).lineLimit(1)
                        Text(trip.dateRangeText).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
                .card(cornerRadius: AppCard.chipRadius)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)

            Button {
                postcardRequest = AppViewModel.PostcardRequest(day: memory.date, tripID: trip.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(Self.accent)
                        .frame(width: 30)
                    Text("The day's postcard").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
                .card(cornerRadius: AppCard.chipRadius)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Loading

    private func load() async {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(0.1)) { appeared = true }
        // The cover the Dashboard card shows, so the page opens on the same photo; then the
        // day. The first time, Vision then picks the day's best photo, which cross-fades in and
        // is remembered for the card and every later visit.
        let firstID = MemoryCoverStore.coverID(for: memory)
        await setCover(firstID)
        let loaded = await appVM.memoryDay(for: memory)
        withAnimation(.easeOut(duration: 0.35)) { day = loaded }
        if let best = await MemoryCoverStore.pickIfNeeded(for: memory), best != firstID {
            await setCover(best)
        }
    }

    private func setCover(_ id: String?) async {
        guard let image = await MemoryPhotoLoader.image(id, size: CGSize(width: 1200, height: 1400)) else { return }
        cover = image
        coverID = id
    }

    // MARK: - Text

    private var yearsAgoToday: String {
        memory.yearsAgo == 1 ? String(localized: "1 year ago today")
                             : String(localized: "\(memory.yearsAgo) years ago today")
    }

    private var longDate: String {
        memory.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Map

/// The day's route on a live map: the line between the photos, a dot where the day started
/// and one where it ended.
private struct MemoryRouteMap: View {
    let route: [CLLocationCoordinate2D]
    let accent: Color

    var body: some View {
        Map(initialPosition: .rect(rect), interactionModes: [.pan, .zoom]) {
            if route.count > 1 {
                MapPolyline(coordinates: route)
                    .stroke(LinearGradient(colors: [accent, .pink], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let first = route.first {
                Annotation("", coordinate: first) { dot(.white, ring: accent) }
            }
            if route.count > 1, let last = route.last {
                Annotation("", coordinate: last) { dot(accent, ring: .white) }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
    }

    private func dot(_ fill: Color, ring: Color) -> some View {
        Circle().fill(fill)
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(ring, lineWidth: 3))
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
    }

    /// The route with some room around it, and never tighter than about 2 km.
    private var rect: MKMapRect {
        let points = route.map(MKMapPoint.init)
        var rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let minimum = 2_000 * MKMapPointsPerMeterAtLatitude(route.first?.latitude ?? 0)
        let width = max(rect.width * 1.5, minimum)
        let height = max(rect.height * 1.5, minimum)
        rect = MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        return rect
    }
}

// MARK: - Photos

/// A photo filling its frame, any aspect (`PhotoThumbnail` is square-only).
private struct MemoryPhotoTile: View {
    let assetID: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: image != nil)
        .task(id: assetID) {
            image = await MemoryPhotoLoader.image(assetID, size: CGSize(width: 450, height: 600))
        }
    }
}

enum MemoryPhotoLoader {
    static func image(_ id: String?, size: CGSize) async -> UIImage? {
        guard let id,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: .aspectFill, options: options
            ) { image, _ in continuation.resume(returning: image) }
        }
    }
}
