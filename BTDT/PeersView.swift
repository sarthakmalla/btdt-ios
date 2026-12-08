import SwiftUI

enum PeerFilter: String, CaseIterable {
    case all = "All"
    case topAura = "Top Aura"
}

private enum ActivePeerSheet: Identifiable {
    case detail(Peer)
    case book(Peer)

    var id: String {
        switch self {
        case .detail(let p): return "detail-\(p.id.uuidString)"
        case .book(let p): return "book-\(p.id.uuidString)"
        }
    }
}

struct PeersView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var filter: PeerFilter = .all
    @State private var searchText = ""
    @State private var isSearchExpanded = false
    @FocusState private var searchFocused: Bool
    @State private var activeSheet: ActivePeerSheet? = nil
    @State private var pendingBookMentor: Peer? = nil
    @State private var selectedGroup: RemotePeerGroup? = nil
    @State private var actionError: String? = nil
    @State private var groupError: String? = nil
    @State private var openingChatPeerId: String? = nil
    @State private var joiningGroupId: String? = nil

    private func routeMatchScore(for peer: Peer) -> Int {
        var score = 0
        if !store.universityUndecided,
           !store.targetUniversity.isEmpty,
           let mentorUni = peer.targetUniversity {
            let lhs = UniversityCatalog.canonicalName(for: mentorUni)
            let rhs = UniversityCatalog.canonicalName(for: store.targetUniversity)
            if lhs.caseInsensitiveCompare(rhs) == .orderedSame {
                score += 2
            }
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
                || (peer.homeCountry ?? "").localizedCaseInsensitiveContains(searchText)
                || (peer.targetCountry ?? "").localizedCaseInsensitiveContains(searchText)
                || peer.languages.contains(where: { $0.localizedCaseInsensitiveContains(searchText) })
        }
        switch filter {
        case .all: return base
        case .topAura: return base.sorted { $0.aura > $1.aura }
        }
    }

    private func openChat(with peer: Peer) {
        let key = peer.remoteId ?? peer.id.uuidString
        guard openingChatPeerId != key else { return }
        actionError = nil
        if store.threads.contains(where: { ($0.peer.remoteId != nil && $0.peer.remoteId == peer.remoteId) || $0.peer.id == peer.id }) {
            store.selectedTab = 2
            return
        }
        guard let mentorId = peer.remoteId else {
            store.threads.insert(ChatThread(peer: peer, messages: [], unread: false), at: 0)
            store.selectedTab = 2
            return
        }
        openingChatPeerId = key
        Task {
            defer { openingChatPeerId = nil }
            do {
                if let remote = try await SupabaseService.shared.createOrGetThread(mentorId: mentorId) {
                    let threadId = UUID(uuidString: remote.id) ?? BTDTStore.deterministicUUID(seed: "thread:\(remote.id)")
                    if !store.threads.contains(where: { $0.remoteId == remote.id }) {
                        store.threads.insert(ChatThread(id: threadId, remoteId: remote.id, peer: peer, messages: [], unread: false), at: 0)
                    }
                    store.selectedTab = 2
                }
            } catch {
                actionError = "Could not start chat: \(error.localizedDescription)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isSearchExpanded || !searchText.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.crimzon)
                        TextField("Search mentors, uni, country or language", text: $searchText)
                            .focused($searchFocused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                        if !searchText.isEmpty || isSearchExpanded {
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    searchText = ""
                                    isSearchExpanded = false
                                    searchFocused = false
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassPill(interactive: false)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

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

                if let actionError {
                    Text(actionError)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 10) {
                    if filteredPeers.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "person.2.slash")
                                .font(.title2)
                                .foregroundStyle(Color.crimzon)
                            Text("No verified mentors yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Approved mentors from Supabase will appear here automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .liquidGlassSurface(cornerRadius: 14)
                    } else {
                        ForEach(filteredPeers) { peer in
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                activeSheet = .detail(peer)
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack(alignment: .bottomTrailing) {
                                        if let urlStr = peer.avatarUrl, let url = URL(string: urlStr) {
                                            AsyncImage(url: url) { phase in
                                                if let img = phase.image {
                                                    img.resizable().scaledToFill()
                                                } else {
                                                    Circle().fill(Color.crimzon.opacity(0.22))
                                                }
                                            }
                                            .frame(width: 40, height: 40)
                                            .clipShape(Circle())
                                        } else {
                                            Circle()
                                                .fill(Color.crimzon.opacity(0.22))
                                                .frame(width: 40, height: 40)
                                                .overlay(
                                                    Text(String(peer.name.prefix(1)))
                                                        .font(.subheadline.bold())
                                                        .foregroundStyle(Color.crimzon)
                                                )
                                        }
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
                                                .foregroundStyle(.primary)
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
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            let peerAllowsBooking = peer.acceptAsync || peer.acceptCalls || peer.acceptPickup
                            HStack(spacing: 8) {
                                Button("Message") { openChat(with: peer) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                Button(peerAllowsBooking ? "Book Session" : "Paused") {
                                    activeSheet = .book(peer)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(!peerAllowsBooking)
                                Spacer()
                                Text(peer.languages.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(12)
                        .liquidGlassSurface(cornerRadius: 14)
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
                                        .foregroundStyle(.primary)
                                    Text("\(group.home_country) → \(group.university)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let m = membership {
                                    if m.status == "rejected" {
                                        Button("Re-request") {
                                            guard joiningGroupId == nil else { return }
                                            joiningGroupId = group.id
                                            Task {
                                                defer { joiningGroupId = nil }
                                                do {
                                                    try await SupabaseService.shared.requestGroupJoin(groupId: group.id)
                                                    store.myGroupMemberships = try await SupabaseService.shared.fetchMyGroupMemberships()
                                                    groupError = nil
                                                } catch {
                                                    groupError = error.localizedDescription
                                                }
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.orange)
                                        .controlSize(.mini)
                                        .disabled(joiningGroupId == group.id)
                                    } else if m.status == "approved" {
                                        Button {
                                            selectedGroup = group
                                        } label: {
                                            Text("Open Group")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Color.green.opacity(0.2), in: Capsule())
                                                .foregroundStyle(.green)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text(m.status.capitalized)
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.orange.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                } else {
                                    Button("Request Join") {
                                        guard joiningGroupId == nil else { return }
                                        joiningGroupId = group.id
                                        Task {
                                            defer { joiningGroupId = nil }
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
                                    .disabled(joiningGroupId == group.id)
                                }
                            }
                            .padding(12)
                            .liquidGlassSurface(cornerRadius: 14)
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
            .padding(.bottom, 86)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await store.loadFromSupabase()
            }
            }
            .background(AltiqBackground())
            .navigationTitle("Mentors")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.selectedTab = 0 } label: { BTDTLogoMark(size: 18) }
                }
                .hideGlassBackground()
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text("\(routePeers.filter(\.isOnline).count) Online")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                if isSearchExpanded {
                                    searchText = ""
                                    isSearchExpanded = false
                                    searchFocused = false
                                } else {
                                    isSearchExpanded = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(60))
                                        searchFocused = true
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: isSearchExpanded ? "xmark" : "magnifyingglass")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isSearchExpanded ? Color.crimzon : .primary)
                                .frame(width: 30, height: 30)
                                .liquidGlassPill(interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .hideGlassBackground()
            }
            .sheet(item: $activeSheet, onDismiss: {
                if let next = pendingBookMentor {
                    pendingBookMentor = nil
                    activeSheet = .book(next)
                }
            }) { sheet in
                switch sheet {
                case .detail(let mentor):
                    MentorDetailSheet(mentor: mentor, onMessage: {
                        activeSheet = nil
                        openChat(with: mentor)
                    }, onBook: {
                        pendingBookMentor = mentor
                        activeSheet = nil
                    })
                case .book(let mentor):
                    BookSessionSheet(mentor: mentor) { tier, slot in
                        if let mentorId = mentor.remoteId {
                            let duplicate = store.sessions.contains {
                                $0.mentorId == mentorId
                                && ["pending", "confirmed"].contains($0.status.lowercased())
                                && $0.dateLabel == slot
                            }
                            if duplicate {
                                throw NSError(domain: "BTDTBooking", code: 409, userInfo: [NSLocalizedDescriptionKey: "You already have an active booking with \(mentor.name) for \(slot)."])
                            }
                            let cleanTier: String
                            let price: Int
                            if tier.contains("Async") {
                                cleanTier = "Async Q&A"; price = 15
                            } else if tier.contains("Airport") {
                                cleanTier = "Airport Concierge"; price = 80
                            } else {
                                cleanTier = "1-on-1 Video Call"; price = 25
                            }
                            guard let created = try await SupabaseService.shared.createBooking(mentorId: mentorId, tier: cleanTier, priceEur: price, notes: slot) else {
                                throw NSError(domain: "BTDTBooking", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unable to create booking. Please check your connection."])
                            }
                            let newSession = SessionBooking(
                                id: UUID(uuidString: created.id) ?? BTDTStore.deterministicUUID(seed: "session:\(created.id)"),
                                remoteId: created.id,
                                mentorId: mentorId,
                                peerName: mentor.name,
                                type: "\(cleanTier) (€\(price))",
                                dateLabel: slot,
                                status: "Pending"
                            )
                            store.sessions.insert(newSession, at: 0)
                        } else {
                            let newSession = SessionBooking(peerName: mentor.name, type: tier, dateLabel: slot, status: "Pending")
                            store.sessions.insert(newSession, at: 0)
                        }
                        activeSheet = nil
                        store.selectedTab = 4
                    }
                }
            }
            .sheet(item: $selectedGroup) { group in
                NavigationStack {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(group.name)
                            .font(.title3.bold())
                        Text("\(group.home_country) → \(group.university)")
                            .font(.subheadline)
                            .foregroundStyle(Color.crimzon)
                        Text("Your membership is approved. Message verified mentors matching \(group.university) in the Mentors tab to coordinate arrivals and housing.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button {
                            searchText = group.university
                            selectedGroup = nil
                        } label: {
                            Text("Filter Mentors at \(group.university)")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.crimzon)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(20)
                    .background(AltiqBackground())
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { selectedGroup = nil }
                                .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium])
                .preferredColorScheme(.light)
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
                        PeerAvatarView(name: mentor.name, avatarUrl: mentor.avatarUrl, size: 64)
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
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("LANGUAGES & AVAILABILITY")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(mentor.languages.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold))
                        if let days = mentor.availableDaysLabel, let start = mentor.availableStart, let end = mentor.availableEnd {
                            Text("Available \(days) · \(start)–\(end)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(mentor.isOnline ? "Online now · Typically replies in ~\(mentor.replyMinutes) min" : "Typically replies in ~\(mentor.replyMinutes) min")
                            .font(.caption)
                            .foregroundStyle(mentor.isOnline ? .green : .secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    HStack(spacing: 12) {
                        let mentorAcceptsAny = mentor.acceptAsync || mentor.acceptCalls || mentor.acceptPickup
                        Button(action: onMessage) {
                            Text("Message")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.cardSurface)
                                .foregroundStyle(.primary)
                                .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 1))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(action: onBook) {
                            Text(mentorAcceptsAny ? "Book Session" : "Bookings Paused")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(mentorAcceptsAny ? Color.crimzon : Color.black.opacity(0.08))
                                .foregroundStyle(mentorAcceptsAny ? .white : .secondary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!mentorAcceptsAny)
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
                .hideGlassBackground()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct BookSessionSheet: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    let mentor: Peer
    let onConfirm: (String, String) async throws -> Void

    @State private var selectedTier = ""
    @State private var selectedSlot = ""
    @State private var isBooking = false
    @State private var bookingError: String? = nil

    private var tiers: [String] {
        var out: [String] = []
        if mentor.acceptAsync { out.append("Async Q&A (€15)") }
        if mentor.acceptCalls { out.append("1-on-1 Video Call (€25)") }
        if mentor.acceptPickup { out.append("Airport Concierge (€80)") }
        return out
    }
    private var slots: [String] {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "EEE"
        let cal = Calendar.current
        let allowedDays = Set(
            (mentor.availableDaysLabel ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        let windowText: String
        if let start = mentor.availableStart, !start.isEmpty, let end = mentor.availableEnd, !end.isEmpty {
            windowText = "\(start)–\(end)"
        } else {
            windowText = "Flexible"
        }
        var picked: [String] = []
        for offset in 1...7 where picked.count < 2 {
            guard let date = cal.date(byAdding: .day, value: offset, to: Date()) else { continue }
            let dayName = fmt.string(from: date)
            if allowedDays.isEmpty || allowedDays.contains(dayName.lowercased()) {
                picked.append("\(dayName) · \(windowText)")
            }
        }
        if picked.isEmpty {
            let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
            let dayAfter = cal.date(byAdding: .day, value: 2, to: Date()) ?? Date()
            picked = ["\(fmt.string(from: tomorrow)) · Morning", "\(fmt.string(from: dayAfter)) · Evening"]
        }
        picked.append("Next Available")
        return picked
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    PeerAvatarView(name: mentor.name, avatarUrl: mentor.avatarUrl, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mentor.name).font(.headline)
                        Text("\(mentor.degree)\(mentor.year.isEmpty ? "" : " · \(mentor.year)")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if tiers.isEmpty {
                    Text("This mentor is currently not accepting new bookings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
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
                                .background(selected ? Color.crimzon.opacity(0.14) : Color.cardSurface)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Color.crimzon : Color.surfaceBorder, lineWidth: 1))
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
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 6)
                                        .background(selected ? Color.crimzon : Color.cardSurface)
                                        .foregroundStyle(selected ? .white : .primary)
                                        .overlay(Capsule().stroke(selected ? Color.crimzon : Color.surfaceBorder, lineWidth: 0.8))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if let bookingError {
                    Text(bookingError)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Spacer()

                Button {
                    guard !isBooking, !tiers.isEmpty else { return }
                    let chosenTier = selectedTier.isEmpty ? (tiers.first ?? "1-on-1 Video Call (€25)") : selectedTier
                    let chosenSlot = selectedSlot.isEmpty ? (slots.first ?? "Next Available") : selectedSlot
                    bookingError = nil
                    isBooking = true
                    Task {
                        defer { isBooking = false }
                        do {
                            try await onConfirm(chosenTier, chosenSlot)
                        } catch {
                            bookingError = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        if isBooking { ProgressView().tint(.white) }
                        Text(isBooking ? "Booking..." : "Confirm Booking")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.crimzon.opacity(isBooking || tiers.isEmpty ? 0.45 : 1.0))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isBooking || tiers.isEmpty)
            }
            .padding(20)
            .background(AltiqBackground())
            .navigationTitle("Book Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .onAppear {
                if selectedTier.isEmpty || !tiers.contains(selectedTier) {
                    selectedTier = tiers.contains("1-on-1 Video Call (€25)") ? "1-on-1 Video Call (€25)" : (tiers.first ?? "")
                }
                if selectedSlot.isEmpty {
                    selectedSlot = slots.first ?? "Next Available"
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.light)
    }
}
