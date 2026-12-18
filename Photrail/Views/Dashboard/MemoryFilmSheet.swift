import SwiftUI

/// Plays an "On this day" film and shares it, or the still memory card (its last frame).
/// Follows the trip film: watching is free, exporting uses the free film or Lifetime.
struct MemoryFilmSheet: View {
    let day: MemoryDay

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM

    @State private var assets = MemoryFilmAssets.empty
    @State private var loaded = false
    @State private var loopStart = Date()
    @State private var exporting = false
    @State private var exportProgress: Double = 0
    @State private var videoError: String?
    @State private var showPaywall = false
    @State private var claimRevision = 0

    /// Shares the one free film with trips: keyed apart so it never matches a trip id.
    private var filmID: String { "memory:\(day.memory.id)" }

    private var film: MemoryFilm? {
        loaded ? MemoryFilm(day: day, assets: assets) : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                canvas
                actions
            }
            .navigationTitle("On This Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }.disabled(exporting)
                }
            }
            .task { await prepare() }
            .overlay { if exporting { exportOverlay } }
            .interactiveDismissDisabled(exporting)
            .alert("Couldn't create the video", isPresented: videoErrorBinding) {
                Button("OK", role: .cancel) { videoError = nil }
            } message: {
                Text(videoError ?? "")
            }
            .sheet(isPresented: $showPaywall) { LifetimePaywallView() }
        }
    }

    private var canvas: some View {
        SharePreviewCanvas(size: MemoryFilmView.canvasSize) {
            ZStack {
                if let film {
                    TimelineView(.animation) { timeline in
                        MemoryFilmView(day: day, assets: assets, film: film,
                                       progress: loopProgress(at: timeline.date, film: film))
                    }
                } else {
                    MemoryShareCardView(memory: day.memory, cover: nil)
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Preparing film…")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 26)
                    }
                }
            }
        }
    }

    /// Holds a beat on the end card before looping, so it can be read.
    private func loopProgress(at date: Date, film: MemoryFilm) -> Double {
        let cycle = film.duration + 1.2
        let elapsed = date.timeIntervalSince(loopStart).truncatingRemainder(dividingBy: cycle)
        return min(elapsed / film.duration, 1)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    guard canExport else { showPaywall = true; return }
                    Task { await exportFilm() }
                } label: {
                    Label("Share film", systemImage: canExport ? "square.and.arrow.up" : "lock.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(.white)
                }
                .disabled(exporting || (canExport && film == nil))

                Button { shareImage() } label: {
                    Image(systemName: "photo")
                        .font(.headline)
                        .frame(width: 54, height: 54)
                        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(.tint)
                }
                .disabled(exporting)
                .accessibilityLabel(Text("Share image"))
            }

            if let caption {
                Text(caption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private var canExport: Bool {
        _ = claimRevision
        return FreeFilmAllowance.canExport(tripID: filmID, hasLifetime: appVM.hasLifetime)
    }

    private var caption: LocalizedStringKey? {
        _ = claimRevision
        switch FreeFilmAllowance.status(tripID: filmID, hasLifetime: appVM.hasLifetime) {
        case .unlimited:      return nil
        case .freeLeft:       return "Your first film is free"
        case .thisTripIsFree: return "Your free film"
        case .locked:         return "Unlimited films with Lifetime"
        }
    }

    private func prepare() async {
        guard !loaded else { return }
        assets = await MemoryFilmAssets.load(for: day)
        loopStart = Date()
        loaded = true
    }

    private func exportFilm() async {
        guard let film else { return }
        exporting = true
        exportProgress = 0
        defer { exporting = false }
        do {
            let url = try ShareVideoFile.makeURL(named: "Photrail — On this day in \(day.memory.year)")
            let output = try await ShareVideoRenderer.export(
                config: ShareVideoRenderer.Config(duration: film.duration),
                outputURL: url,
                onProgress: { exportProgress = $0 }
            ) { progress in
                MemoryFilmView(day: day, assets: assets, film: film, progress: progress)
            }
            if !appVM.hasLifetime {
                FreeFilmAllowance.claim(tripID: filmID)
                claimRevision += 1
            }
            // Deleted only once the sheet closes: the receiving app reads the file lazily.
            SharePresenter.present([output]) { ShareVideoFile.remove(output) }
        } catch is CancellationError {
        } catch {
            videoError = error.localizedDescription
        }
    }

    private var exportOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: exportProgress)
                    .progressViewStyle(.linear)
                    .frame(width: 180)
                Text("Creating video…")
                    .font(.subheadline.weight(.semibold))
                Text(exportProgress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private var videoErrorBinding: Binding<Bool> {
        Binding(get: { videoError != nil }, set: { if !$0 { videoError = nil } })
    }

    private func shareImage() {
        if let image = ShareCardRenderer.render(
            MemoryShareCardView(memory: day.memory, cover: assets.cover),
            baseSize: MemoryShareCardView.canvasSize,
            opaque: true
        ) {
            SharePresenter.present([image])
        }
    }
}
