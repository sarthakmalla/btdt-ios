import SwiftUI

enum PeerFilter: String, CaseIterable {
    case all = "All"
    case topAura = "Top Aura"
}

struct PeersView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var filter: PeerFilter = .all
    @State private var searchText = ""
    @State private var selectedMentor: Peer? = nil
    @State private var bookingMentor: Peer? = nil
    @State private var groupError: String? = nil

    private func routeMatchScore(for peer: Peer) -> Int {
        var score = 0
        if !store.universityUndecided,
           !store.targetUniversity.isEmpty,
           let mentorUni = peer.targetUniversity,
           mentorUni.caseInsensitiveCompare(store.targetUniversity) == .orderedSame {
            score += 2
        }
        if !store.targetCountry.isEmpty,
           let mentorCountry = peer.targetCountry,
           mentorCountry.caseInsensitiveCompare(store.targetCountry) == .orderedSame {
            score += 1
        }
        if !store.homeCountry.isEmpty,
           let mentorHome = peer.homeCountry,
           mentorHome.caseInsensitiveCompare(store.homeCountry) == .orderedSame {
            score += 1
        }
        return score
    }

    private var routePeers: [Peer] {
        store.peers.sorted {
            let s0 = routeMatchScore(for: $0)
            let s1 = routeMatchScore(for: $1)
            if s0 != s1 { return s0 > s1 }
            return $0.aura > $1.aura
        }
    }

    var filteredPeers: [Peer] {
        let base = routePeers.filter { peer in
            searchText.isEmpty
                || peer.name.localizedCaseInsensitiveContains(searchText)
                || peer.degree.localizedCaseInsensitiveContains(searchText)
                || (peer.targetUniversity ?? "").localizedCaseInsensitiveContains(searchText)
        }
        switch filter {
        case .all: return base
        case .topAura: return base.sorted { $0.aura > $1.aura }
        }
    }

    private func openChat(with peer: Peer) {
        if !store.threads.contains(where: { $0.peer.name == peer.name }) {
            store.threads.insert(
                ChatThread(peer: peer, messages: [], unread: false),
                at: 0
            )
        }
        if let mentorId = peer.remoteId {
            Task {
                if let remote = try? await SupabaseService.shared.createOrGetThread(mentorId: mentorId),
                   let idx = store.threads.firstIndex(where: { $0.peer.name == peer.name }) {
                    store.threads[idx].remoteId = remote.id
                }
            }
        }
        store.selectedTab = 2
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                Picker("Filter", selection: $filter) {
                    ForEach(PeerFilter.allCases, id: \.self) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("\(store.homeCountry) → \(store.universityUndecided ? store.targetCountry : store.targetUniversity)")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                    Spacer()
                    Text("\(filteredPeers.count) mentors")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 10) {
                    if filteredPeers.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "person.2.slash")
                                .font(.title2)
                                .foregroundStyle(Color.crimzon)
                            Text("No verified mentors yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Approved mentors from Supabase will appear here automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        ForEach(filteredPeers) { peer in
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                selectedMentor = peer
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack(alignment: .bottomTrailing) {
                                        Circle()
                                            .fill(Color.crimzon.opacity(0.22))
                                            .frame(width: 40, height: 40)
                                            .overlay(
                                                Text(String(peer.name.prefix(1)))
                                                    .font(.subheadline.bold())
                                                    .foregroundStyle(Color.crimzon)
                                            )
                                        if peer.isOnline {
                                            Circle()
                                                .fill(Color.green)
                                                .frame(width: 10, height: 10)
                                                .overlay(Circle().stroke(Color.cardSurface, lineWidth: 1.5))
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(peer.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
                                            if routeMatchScore(for: peer) > 0 {
                                                Text("Route Match")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(Color.crimzon)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Color.crimzon.opacity(0.16))
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text("\(peer.degree)\(peer.year.isEmpty ? "" : " · \(peer.year)")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("\(peer.aura) Aura")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(Color.crimzon)
                                        Text(peer.isOnline ? "~\(peer.replyMinutes)m" : "Offline")
                                            .font(.caption2)
                                            .foregroundStyle(peer.isOnline ? .green : .secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Text(peer.bio.isEmpty ? "Verified campus mentor\(peer.targetUniversity.map { " at \($0)" } ?? " on BTDT")." : peer.bio)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)

                            HStack(spacing: 8) {
                                Button("Message") { openChat(with: peer) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                Button("Book Session") { bookingMentor = peer }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                Spacer()
                                Text(peer.languages.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }

                if !store.peerGroups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CAMPUS PEER GROUPS")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        ForEach(store.peerGroups) { group in
                            let membership = store.myGroupMemberships.first(where: { $0.group_id == group.id })
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text("\(group.home_country) → \(group.university)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let m = membership {
                                    Text(m.status.capitalized)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background((m.status == "approved" ? Color.green : (m.status == "rejected" ? Color.red : Color.orange)).opacity(0.2), in: Capsule())
                                        .foregroundStyle(m.status == "approved" ? .green : (m.status == "rejected" ? .red : .orange))
                                } else {
                                    Button("Request Join") {
                                        Task {
                                            do {
                                                try await SupabaseService.shared.requestGroupJoin(groupId: group.id)
                                                store.myGroupMemberships = try await SupabaseService.shared.fetchMyGroupMemberships()
                                                groupError = nil
                                            } catch {
                                                groupError = error.localizedDescription
                                            }
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.crimzon)
                                    .controlSize(.mini)
                                }
                            }
                            .padding(12)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .padding(.top, 6)
                    if let groupError {
                        Text(groupError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 84)
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .background(AltiqBackground())
            .navigationTitle("Mentors")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search mentors or degrees")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.selectedTab = 0 } label: { BTDTLogoMark(size: 18) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 4) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("\(routePeers.filter(\.isOnline).count) Online")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
            .sheet(item: $selectedMentor) { mentor in
                MentorDetailSheet(mentor: mentor, onMessage: {
                    selectedMentor = nil
                    openChat(with: mentor)
                }, onBook: {
                    selectedMentor = nil
                    bookingMentor = mentor
                })
            }
            .sheet(item: $bookingMentor) { mentor in
                BookSessionSheet(mentor: mentor) { tier, slot in
                    let newSession = SessionBooking(peerName: mentor.name, type: tier, dateLabel: slot, status: "Pending")
                    store.sessions.insert(newSession, at: 0)
                    if let mentorId = mentor.remoteId {
                        let cleanTier: String
                        let price: Int
                        if tier.contains("Async") {
                            cleanTier = "Async Q&A"; price = 15
                        } else if tier.contains("Airport") {
                            cleanTier = "Airport Concierge"; price = 80
                        } else {
                            cleanTier = "1-on-1 Video Call"; price = 25
                        }
                        Task {
                            if let created = try? await SupabaseService.shared.createBooking(mentorId: mentorId, tier: cleanTier, priceEur: price, notes: slot),
                               let idx = store.sessions.firstIndex(where: { $0.id == newSession.id }) {
                                store.sessions[idx].remoteId = created.id
                            }
                        }
                    }
                    bookingMentor = nil
                    store.selectedTab = 4
                }
            }
        }
    }
}

private struct MentorDetailSheet: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    let mentor: Peer
    let onMessage: () -> Void
    let onBook: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Circle()
                            .fill(Color.crimzon.opacity(0.22))
                            .frame(width: 64, height: 64)
                            .overlay(Text(String(mentor.name.prefix(1))).font(.title2.bold()).foregroundStyle(Color.crimzon))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mentor.name).font(.title3.bold())
                            Text("\(mentor.degree)\(mentor.year.isEmpty ? "" : " · \(mentor.year)")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(mentor.aura) Aura · ~\(mentor.replyMinutes)m avg reply")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("ABOUT")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(mentor.bio.isEmpty ? "Verified campus mentor on BTDT." : mentor.bio)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("LANGUAGES & AVAILABILITY")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(mentor.languages.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold))
                        Text(mentor.isOnline ? "Online now · Typically replies in ~\(mentor.replyMinutes) min" : "Typically replies in ~\(mentor.replyMinutes) min")
                            .font(.caption)
                            .foregroundStyle(mentor.isOnline ? .green : .secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    HStack(spacing: 12) {
                        Button(action: onMessage) {
                            Text("Message")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.cardSurface)
                                .foregroundStyle(.white)
                                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(action: onBook) {
                            Text("Book Session")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.crimzon)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(AltiqBackground())
            .navigationTitle("Mentor Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(Color.crimzon)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct BookSessionSheet: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    let mentor: Peer
    let onConfirm: (String, String) -> Void

    @State private var selectedTier = "1-on-1 Video Call (€25)"
    @State private var selectedSlot = ""

    private let tiers = ["Async Q&A (€15)", "1-on-1 Video Call (€25)", "Airport Concierge (€80)"]
    private var slots: [String] {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE"
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        let dayAfter = cal.date(byAdding: .day, value: 2, to: Date()) ?? Date()
        return ["\(fmt.string(from: tomorrow)) · Morning", "\(fmt.string(from: dayAfter)) · Evening", "Next Available"]
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color.crimzon.opacity(0.22))
                        .frame(width: 42, height: 42)
                        .overlay(Text(String(mentor.name.prefix(1))).font(.headline.bold()).foregroundStyle(Color.crimzon))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mentor.name).font(.headline)
                        Text("\(mentor.degree)\(mentor.year.isEmpty ? "" : " · \(mentor.year)")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("SESSION TYPE")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.secondary)
                    ForEach(tiers, id: \.self) { tier in
                        let selected = selectedTier == tier
                        Button { selectedTier = tier } label: {
                            HStack {
                                Text(tier).font(.subheadline.weight(.semibold))
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.crimzon)
                                }
                            }
                            .padding(12)
                            .background(selected ? Color.crimzon.opacity(0.18) : Color.cardSurface)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Color.crimzon : Color.white.opacity(0.08), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("TIME SLOT")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(slots, id: \.self) { slot in
                            let selected = selectedSlot == slot
                            Button { selectedSlot = slot } label: {
                                Text(slot)
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(selected ? Color.crimzon : Color.cardSurface)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Button {
                    onConfirm(selectedTier, selectedSlot.isEmpty ? (slots.first ?? "Tomorrow") : selectedSlot)
                } label: {
                    Text("Confirm Booking")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.crimzon)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(AltiqBackground())
            .navigationTitle("Book Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.crimzon)
                }
            }
        }
        .presentationDetents([.large])
    }
}
