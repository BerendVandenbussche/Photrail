import SwiftUI
import MapKit

/// A wonder you saw, as something to look back on: your best photo of it, each time you were
/// there with its photos, where you stood when you took them, and how many of the seven World
/// Wonders you've seen.
struct WonderDetailView: View {
    let stat: WonderStat

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM

    @State private var story: WonderStory?
    @State private var cover: UIImage?
    @State private var coverID: String?
    @State private var showAllVisits = false
    @State private var heroScroll = ScrollOffset()
    private static let visitPreviewCount = 4

    private var wonder: Wonder { stat.wonder }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    hero
                    if let story {
                        if !story.visits.isEmpty { visitsSection(story.visits) }
                        if !story.spots.isEmpty { spotsSection(story.spots) }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 20)
                    }
                    if wonder.category == .sevenWonders { sevenWondersSection }
                }
                .padding(.bottom, 30)
            }
            .trackScrollOffset(heroScroll)
            .ignoresSafeArea(edges: .top)
            .background(Color(.systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task {
                let loaded = await appVM.wonderStory(for: stat)
                withAnimation(.easeOut(duration: 0.35)) { story = loaded }
            }
            .task { await loadCover() }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        StoryHero(cover: cover, coverID: coverID, height: stat.seen ? 440 : 300,
                  placeholder: wonder.emoji, scroll: heroScroll) {
            if let last = stat.lastSeen {
                let ago = StoryPill.ago(last)
                StoryPill(text: (story?.visits.count ?? 1) > 1 ? String(localized: "Last seen \(ago)")
                                                               : String(localized: "Seen \(ago)"))
            }

            Text(wonder.name)
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.55)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 3)

            Text(verbatim: "\(wonder.flagEmoji) \(placeText) · \(kindText)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)

            if stat.seen {
                NavigationLink {
                    PhotosPage(title: wonder.name, photoIDs: stat.photoIDs)
                } label: {
                    AllPhotosPill(count: stat.photoCount)
                }
                .buttonStyle(.pressable)
                .padding(.top, 4)
            }
        }
    }

    /// "Rome, Italy".
    private var placeText: String {
        let country = CountryCatalog.name(for: story?.countryCode ?? wonder.countryCode)
        return story?.city.map { "\($0), \(country)" } ?? country
    }

    private var kindText: String {
        wonder.category == .sevenWonders ? String(localized: "World Wonder") : String(localized: "Landmark")
    }

    // MARK: - Visits

    private func visitsSection(_ visits: [WonderStory.Visit]) -> some View {
        let shown = showAllVisits ? visits : Array(visits.prefix(Self.visitPreviewCount))
        return LazyVStack(alignment: .leading, spacing: 20) {
            SectionHeader(title: visits.count == 1 ? "Your visit" : "Your \(visits.count) visits")
                .padding(.horizontal, 20)

            ForEach(shown) { visit in
                VStack(alignment: .leading, spacing: 9) {
                    NavigationLink {
                        if let trip = visit.trip {
                            TripDetailView(trip: trip)
                        } else {
                            PhotosPage(title: dateText(visit), photoIDs: visit.photoIDs)
                        }
                    } label: {
                        StoryRowTitle(title: dateText(visit), subtitle: subtitle(of: visit))
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)
                    PhotoStrip(photoIDs: visit.photoIDs)
                }
            }

            if visits.count > Self.visitPreviewCount {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showAllVisits.toggle() }
                } label: {
                    (showAllVisits ? Text("Show less") : Text("Show all \(visits.count) visits"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                .padding(.horizontal, 20)
            }
        }
    }

    /// "June 13, 2026", or "Jun 13 – 15, 2026" when you came back during the trip.
    private func dateText(_ visit: WonderStory.Visit) -> String {
        Calendar.current.isDate(visit.start, inSameDayAs: visit.end)
            ? visit.start.formatted(.dateTime.day().month(.wide).year())
            : (visit.start..<visit.end).formatted(.interval.day().month(.abbreviated).year())
    }

    private func subtitle(of visit: WonderStory.Visit) -> String {
        let photos = L.photos(visit.photoIDs.count)
        return visit.trip.map { "\($0.displayName) · \(photos)" } ?? photos
    }

    // MARK: - Where you stood

    private func spotsSection(_ spots: [WonderStory.Spot]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: "Where you stood")
                Text("Tap a dot to see the photos taken there.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            WonderSpotsMap(spots: spots)
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.horizontal, 20)
    }

    // MARK: - The seven

    private var sevenWondersSection: some View {
        let seven = appVM.stats.wonders
            .filter { $0.wonder.category == .sevenWonders }
            .sorted { ($0.seen ? 0 : 1, $0.wonder.name) < ($1.seen ? 0 : 1, $1.wonder.name) }
        let seen = seven.filter(\.seen).count
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "\(seen) of \(seven.count) World Wonders")
            FlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(seven) { item in
                    HStack(spacing: 6) {
                        if item.seen {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy))
                        }
                        Text(item.wonder.name).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(item.seen ? Color(red: 0.10, green: 0.07, blue: 0.22) : Color.secondary)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Capsule().fill(item.seen ? StoryColor.pill
                                                         : Color(.secondarySystemGroupedBackground)))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(item.seen ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Loading

    private func loadCover() async {
        guard let id = await WonderCover.resolve(wonderID: wonder.id, candidates: stat.photoIDs),
              let image = await MemoryPhotoLoader.image(id, size: CGSize(width: 1200, height: 1400)) else { return }
        cover = image
        coverID = id
    }
}

/// A close-up map with a dot for every spot where photos were taken. Tapping a dot opens them.
private struct WonderSpotsMap: View {
    let spots: [WonderStory.Spot]
    @State private var opened: WonderStory.Spot?

    var body: some View {
        Map(initialPosition: .region(region), interactionModes: [.pan, .zoom]) {
            ForEach(spots) { spot in
                Annotation(coordinate: CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude)) {
                    Circle()
                        .fill(StoryColor.route)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                        .frame(width: 20, height: 20)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        // Larger than the dot, so it's easy to hit.
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                        .onTapGesture {
                            Haptics.selection()
                            opened = spot
                        }
                        .accessibilityElement()
                        .accessibilityLabel(Text(L.photos(spot.photoIDs.count)))
                        .accessibilityAddTraits(.isButton)
                } label: {
                    EmptyView()
                }
            }
        }
        .fullScreenCover(item: $opened) {
            FullScreenPhotoView(assetIDs: $0.photoIDs, startID: $0.id)
        }
    }

    /// Frames every dot with some room around it.
    private var region: MKCoordinateRegion {
        let latitudes = spots.map(\.latitude), longitudes = spots.map(\.longitude)
        let south = latitudes.min() ?? 0, north = latitudes.max() ?? 0
        let west = longitudes.min() ?? 0, east = longitudes.max() ?? 0
        let minimum = WonderStoryBuilder.minimumSpan
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((north - south) * 1.4, minimum),
                                   longitudeDelta: max((east - west) * 1.4, minimum)))
    }
}

#Preview {
    WonderDetailView(stat: TravelStats.mock.wonders.first { $0.seen } ?? TravelStats.mock.wonders[0])
        .environment(AppViewModel.preview)
}
