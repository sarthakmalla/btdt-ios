import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var cancelError: String? = nil

    private var activeCount: Int {
        store.sessions.filter { !["cancelled", "completed"].contains($0.status.lowercased()) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                if let cancelError {
                    Section {
                        Text(cancelError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                Section("Upcoming & Active") {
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
                                    Text("\(session.type) · \(session.dateLabel)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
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
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.selectedTab = 0 } label: { BTDTLogoMark(size: 18) }
                }
                .hideGlassBackground()
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(activeCount) Active")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
        }
    }
}
