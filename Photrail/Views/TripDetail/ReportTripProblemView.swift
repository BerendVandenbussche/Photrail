import SwiftUI
import UIKit

/// "Report a Problem" on a trip: what's wrong and a description, then the user's own mail
/// app opens with the report so they can read everything before sending it.
struct ReportTripProblemView: View {
    let trip: Trip

    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var problem: TripReport.Problem?
    @State private var details = ""
    @State private var preparing = false
    @State private var mail: Mail?
    @State private var showCopied = false

    private struct Mail: Identifiable {
        let id = UUID()
        let subject: String
        let body: String
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("What's wrong?") {
                    ForEach(TripReport.Problem.allCases) { option in
                        Button {
                            problem = option
                        } label: {
                            HStack {
                                Text(option.title).foregroundStyle(.primary)
                                Spacer()
                                if problem == option {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
                Section {
                    TextField("For example: the trip should end on Sunday",
                              text: $details, axis: .vertical)
                        .lineLimit(4...10)
                } header: {
                    Text("Tell me more")
                } footer: {
                    Text("Your mail app opens with the report, so you can read everything before you send it. It holds no photos, exact locations or dates: only counts per day, the cities and rounded distances from home.")
                }
            }
            .navigationTitle("Report a Problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if preparing {
                        ProgressView()
                    } else {
                        Button("Next") { Task { await prepare() } }
                            .disabled(problem == nil)
                    }
                }
            }
            .sheet(item: $mail) { mail in
                MailComposer(recipient: TripReport.recipient, subject: mail.subject, body: mail.body) { sent in
                    self.mail = nil
                    if sent {
                        Haptics.success()
                        dismiss()
                    }
                }
                .ignoresSafeArea()
            }
            .alert("Report Copied", isPresented: $showCopied) {
                Button("OK") { dismiss() }
            } message: {
                Text("No mail app is set up. Paste the report in an email to \(TripReport.recipient).")
            }
        }
    }

    private func prepare() async {
        guard let problem else { return }
        preparing = true
        defer { preparing = false }
        let subject = TripReport.subject(for: problem)
        let body = await appVM.tripReportBody(for: trip, problem: problem, details: details)

        if MailComposer.canSendMail {
            mail = Mail(subject: subject, body: body)
            return
        }
        // No account in Apple Mail: hand it to whichever mail app handles mailto, and
        // copy it when none does.
        let copy = "To: \(TripReport.recipient)\nSubject: \(subject)\n\n\(body)"
        guard let url = mailtoURL(subject: subject, body: body) else { return copyReport(copy) }
        openURL(url) { opened in
            if opened { dismiss() } else { copyReport(copy) }
        }
    }

    private func copyReport(_ text: String) {
        UIPasteboard.general.string = text
        showCopied = true
    }

    private func mailtoURL(subject: String, body: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = TripReport.recipient
        components.queryItems = [URLQueryItem(name: "subject", value: subject),
                                 URLQueryItem(name: "body", value: body)]
        return components.url
    }
}
