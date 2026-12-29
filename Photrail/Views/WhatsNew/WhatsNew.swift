import SwiftUI

/// A one-time "New in Photrail" announcement, shown by `WhatsNewView`.
///
/// To announce something in a new release: replace `WhatsNew.current` with a new announcement
/// and give it a new `id`. Everyone sees it once. Set `current` to `nil` to show nothing.
struct WhatsNewAnnouncement: Identifiable, Sendable {
    /// Stored once the sheet has been shown. A new id shows it again to everyone.
    let id: String
    let eyebrow: LocalizedStringResource
    let title: LocalizedStringResource
    let rows: [Row]
    /// The main button, if any. Hidden when its action has nothing to act on.
    let action: Action?

    struct Row: Identifiable, Sendable {
        var id: String { symbol }
        let symbol: String
        let color: Color
        let title: LocalizedStringResource
        let detail: LocalizedStringResource
        /// Shown to users without Lifetime instead of `detail`, e.g. to mention a free trial.
        var freeDetail: LocalizedStringResource? = nil

        func detail(hasLifetime: Bool) -> LocalizedStringResource {
            hasLifetime ? detail : (freeDetail ?? detail)
        }
    }

    struct Action: Sendable {
        let title: LocalizedStringResource
        let symbol: String
        let kind: Kind

        /// What the button does. Add a case for each new kind of destination.
        enum Kind: Sendable {
            /// Open the latest finished trip with its film preview open.
            case filmOfLatestTrip
        }
    }
}

enum WhatsNew {
    /// The announcement for this release, or `nil` for none.
    ///
    /// Someone who skipped a release never saw its sheet, and only one is ever shown, so it
    /// depends on the last one seen: who saw 5.15's gets just what's new in 5.16, who saw
    /// 5.14's gets 5.15 as well, and everyone else also the biggest of 5.14. All have the same
    /// id, so any of them counts as seen.
    static func current(lastSeen: String?) -> WhatsNewAnnouncement? {
        switch lastSeen {
        case stories.id, relive.id: stories
        case places.id: storiesSheet(followedBy: relive.rows)
        default: storiesSheet(followedBy: relive.rows + places.rows.prefix(2))
        }
    }

    /// 5.5: sharing. Many users never found the films and share cards behind the toolbar icon.
    static let sharing = WhatsNewAnnouncement(
        id: "sharing-1",
        eyebrow: "New in Photrail",
        title: "Share your travels",
        rows: [
            .init(symbol: "film.fill", color: .pink,
                  title: "Trip films",
                  detail: "Turn any trip into a short video, with maps, photos and stats.",
                  freeDetail: "Turn any trip into a short video, with maps, photos and stats. Your first one is free."),
            .init(symbol: "photo.on.rectangle.angled", color: .blue,
                  title: "Share cards",
                  detail: "Share a trip, your year, your calendar or a memory as an image. Use the share button at the top."),
            .init(symbol: "calendar", color: .orange,
                  title: "Year in Travel",
                  detail: "A film of your whole year."),
        ],
        action: .init(title: "Make a film of my last trip", symbol: "play.fill", kind: .filmOfLatestTrip)
    )

    /// 5.13: everything since 5.9 (build 28): friends, daily postcards, country info, flight
    /// hints, Spotlight and the new animations.
    static let friends = WhatsNewAnnouncement(
        id: "friends-1",
        eyebrow: "New in Photrail",
        title: "Friends, flights and more",
        rows: [
            .init(symbol: "person.2.fill", color: .green,
                  title: "Friends",
                  detail: "See where you rank among your Game Center friends, right on the Dashboard."),
            .init(symbol: "envelope.fill", color: .teal,
                  title: "Daily postcards",
                  detail: "On travel days, an evening postcard of the day's photos, ready to share."),
            .init(symbol: "powerplug.fill", color: .blue,
                  title: "Before you go",
                  detail: "Plugs, languages, currency, time difference and driving side for each country of a planned trip, compared with home."),
            .init(symbol: "airplane", color: .orange,
                  title: "Flight suggestions",
                  detail: "Photrail suggests the flights of past trips from photos taken at airports."),
            .init(symbol: "magnifyingglass", color: .purple,
                  title: "Find trips in Spotlight",
                  detail: "Search for a year or a month, like “June 2025”, to find your trips."),
            .init(symbol: "sparkles", color: .pink,
                  title: "Smoother all round",
                  detail: "Photos zoom open, maps fly to each stop and your numbers count up."),
        ],
        action: nil
    )

    /// 5.14: trips in your own country, and places that aren't trips.
    static let places = WhatsNewAnnouncement(
        id: "places-1",
        eyebrow: "New in Photrail",
        title: "Trips closer to home",
        rows: [
            .init(symbol: "car.fill", color: .green,
                  title: "Trips in your own country",
                  detail: "A weekend in the Ardennes or a road trip across your country now counts: a night away, or a day out far from home."),
            .init(symbol: "mappin.and.ellipse", color: .blue,
                  title: "Your places",
                  detail: "Add where you lived, work or study, or family you visit often, under Home & Places. Photos there aren't trips, just like at home."),
            .init(symbol: "house.lodge.fill", color: .orange,
                  title: "Not a trip?",
                  detail: "Photrail suggests places that look like everyday life, like an internship abroad or weekends with family. Or tap ••• on a trip page."),
            .init(symbol: "exclamationmark.bubble.fill", color: .purple,
                  title: "Something off?",
                  detail: "Tap ••• on a trip and Report a Problem. Your mail app opens with the report, without photos or exact locations, so you can read it before you send it."),
            .init(symbol: "sparkles", color: .pink,
                  title: "A smoother start",
                  detail: "No more empty screen while your trips load, and Game Center only asks you to sign in when you turn it on."),
        ],
        action: nil
    )

    /// 5.15: On This Day as a day to relive, with its own film, and how a trip was travelled.
    static let relive = WhatsNewAnnouncement(
        id: "relive-1",
        eyebrow: "New in Photrail",
        title: "Relive your travels",
        rows: [
            .init(symbol: "clock.arrow.circlepath", color: .orange,
                  title: "On This Day, reimagined",
                  detail: "On days you travelled in earlier years, relive that day: its route on a map, its morning, afternoon and evening, and a film that rolls back the years. Find it on Today."),
            .init(symbol: "bus.fill", color: .teal,
                  title: "How did you travel?",
                  detail: "Add car, train, bus or boat to a trip, not just flights. Flights found in your photos are still suggested."),
        ],
        action: nil
    )

    /// 5.16: new pages for countries, continents, trips and wonders, visited areas along real
    /// region borders, own photos throughout, covers and transport for planned trips, and the
    /// recap as a year-end moment.
    static let stories = storiesSheet(followedBy: [])

    /// 5.16's rows, then those of earlier releases someone missed.
    private static func storiesSheet(followedBy missed: [WhatsNewAnnouncement.Row]) -> WhatsNewAnnouncement {
        WhatsNewAnnouncement(
            id: "stories-1",
            eyebrow: "New in Photrail",
            title: "Every place has a story",
            rows: [
                .init(symbol: "flag.fill", color: .blue,
                      title: "New pages to look back on",
                      detail: "Countries, continents, trips and wonders now show when you were there, on maps you can tap through, with your photos of each place or visit."),
                .init(symbol: "map.fill", color: .green,
                      title: "Region by region",
                      detail: "The areas you've visited now follow real provinces and states. How much of a country you've explored is more precise too, so it may be lower than before."),
                .init(symbol: "photo.fill", color: .purple,
                      title: "Your photos up front",
                      detail: "Today and Places now lead with your own photos, and a wonder you visited gets the big spot on that day's postcard."),
                .init(symbol: "suitcase.fill", color: .indigo,
                      title: "Planned trips",
                      detail: "Give a planned trip its own cover photo, and add how you'll travel: by car, train, bus, boat or plane."),
                .init(symbol: "gift.fill", color: .pink,
                      title: "Your year, at year's end",
                      detail: "Your Year in Travel is now something to look forward to: it comes out on December 15 and stays on Today until January 15. Find earlier years under Me.",
                      freeDetail: "With Lifetime, your Year in Travel is now something to look forward to: it comes out on December 15 and stays on Today until January 15. Find earlier years under Me."),
            ] + missed,
            action: nil
        )
    }
}
