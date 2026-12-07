import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        NavigationStack {
            List {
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
                                        .foregroundStyle(session.status.lowercased() == "cancelled" ? .secondary : Color.crimzon)
                                }
                                HStack {
                                    Text("\(session.type) · \(session.dateLabel)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if session.status.lowercased() == "pending" {
                                        Button("Cancel") {
                                            session.status = "Cancelled"
                                            if let rid = session.remoteId {
                                                Task { try? await SupabaseService.shared.updateBookingStatus(id: rid, status: "cancelled") }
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
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(store.sessions.count) Active")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.crimzon)
                }
            }
        }
    }
}
