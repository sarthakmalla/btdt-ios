import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var cancelError: String? = nil
    @State private var reviewedBookingIds: Set<String> = []
    @State private var reviewTarget: SessionBooking? = nil

    private var activeCount: Int {
        store.sessions.filter { !["cancelled", "completed"].contains($0.status.lowercased()) }.count
    }

    private func loadReviewedBookings() async {
        guard SupabaseConfig.isConfigured else { return }
        if let ids = try? await SupabaseService.shared.fetchMyReviewedBookingIds() {
            reviewedBookingIds = ids
        }
    }

    var body: some View {
        List {
            if let cancelError {
                    Section {
                        Text(cancelError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    if store.sessions.isEmpty {
                        Text("No sessions booked yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach($store.sessions) { $session in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(session.peerName).font(.headline)
                                    Spacer()
                                    Text(session.status)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(session.status.lowercased() == "cancelled" ? .secondary : (session.status.lowercased() == "completed" ? .green : Color.crimzon))
                                }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.type)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Label(session.dateLabel, systemImage: "calendar")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if !session.topic.isEmpty {
                                            Text("“\(session.topic)”")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    if ["pending", "confirmed"].contains(session.status.lowercased()) {
                                        Button("Cancel") {
                                            let prevStatus = session.status
                                            session.status = "Cancelled"
                                            cancelError = nil
                                            if let rid = session.remoteId {
                                                Task {
                                                    do {
                                                        try await SupabaseService.shared.updateBookingStatus(id: rid, status: "cancelled")
                                                    } catch {
                                                        session.status = prevStatus
                                                        cancelError = "Could not cancel booking: \(error.localizedDescription)"
                                                    }
                                                }
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.red)
                                    } else if session.status.lowercased() == "completed",
                                              let bookingId = session.remoteId,
                                              session.mentorId != nil {
                                        if reviewedBookingIds.contains(bookingId) {
                                            Label("Reviewed", systemImage: "checkmark.seal.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.green)
                                        } else {
                                            Button("Rate Mentor") {
                                                reviewTarget = session
                                            }
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.crimzon)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    HStack {
                        Text("Upcoming & Active")
                        Spacer()
                        Text("\(activeCount) Active")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(Color.crimzon)
                    }
                }
        }
        .task {
            await loadReviewedBookings()
        }
        .refreshable {
            await store.loadFromSupabase()
            await loadReviewedBookings()
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $reviewTarget) { session in
            MentorReviewSheet(session: session) { bookingId in
                reviewedBookingIds.insert(bookingId)
                Task { await store.loadFromSupabase() }
            }
        }
    }
}

private struct MentorReviewSheet: View {
    let session: SessionBooking
    let onSubmitted: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rating: Int = 9
    @State private var comment: String = ""
    @State private var isSubmitting = false
    @State private var submitError: String? = nil

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    private func submit() {
        guard let bookingId = session.remoteId,
              let mentorId = session.mentorId,
              !isSubmitting else { return }
        isSubmitting = true
        submitError = nil
        Task {
            defer { isSubmitting = false }
            do {
                _ = try await SupabaseService.shared.submitMentorReview(
                    bookingId: bookingId,
                    mentorId: mentorId,
                    rating: rating,
                    comment: comment
                )
                onSubmitted(bookingId)
                dismiss()
            } catch {
                submitError = "Could not submit review: \(error.localizedDescription)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.peerName)
                            .font(.headline)
                        Text("\(session.type) · \(session.dateLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(1...10, id: \.self) { value in
                            Button {
                                rating = value
                            } label: {
                                Text("\(value)")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        rating == value ? Color.crimzon : Color.black.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .foregroundStyle(rating == value ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Score (Out of 10)")
                } footer: {
                    Text("Selected: \(rating)/10. Ratings update your mentor's Aura score.")
                }

                Section("Comment (Optional)") {
                    TextField("Share what was most helpful...", text: $comment, axis: .vertical)
                        .lineLimit(3...5)
                }

                if let submitError {
                    Section {
                        Text(submitError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Rate Mentor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondary)
                }
                .hideGlassBackground()
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSubmitting ? "Sending..." : "Submit") {
                        submit()
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.crimzon)
                    .disabled(isSubmitting)
                }
                .hideGlassBackground()
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
    }
}
