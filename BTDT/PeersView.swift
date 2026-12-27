import SwiftUI

enum PeerFilter: String, CaseIterable {
    case all = "All"
    case topAura = "Top Aura"

    var localizedTitle: String {
        switch self {
        case .all:
            return String(localized: "common.filter.all", defaultValue: "All")
        case .topAura:
            return String(localized: "peers.filter.top_aura", defaultValue: "Top Aura")
        }
    }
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
        if let existing = store.threads.first(where: { ($0.peer.remoteId != nil && $0.peer.remoteId == peer.remoteId) || $0.peer.id == peer.id }) {
            store.activeThreadId = existing.id
            store.selectedTab = 2
            return
        }
        guard let mentorId = peer.remoteId else {
            let local = ChatThread(peer: peer, messages: [], unread: false)
            store.threads.insert(local, at: 0)
            store.activeThreadId = local.id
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
                    store.activeThreadId = store.threads.first(where: { $0.remoteId == remote.id })?.id ?? threadId
                    store.selectedTab = 2
                }
            } catch {
                actionError = String(localized: "peers.error.start_chat", defaultValue: "Could not start chat: \(error.localizedDescription)")
            }
        }
    }

    private func localizedMembershipStatus(_ status: String) -> String {
        switch status.lowercased() {
        case "pending": return String(localized: "booking.status.pending", defaultValue: "Pending")
        case "approved": return String(localized: "peers.group.status.approved", defaultValue: "Approved")
        case "rejected": return String(localized: "peers.group.status.rejected", defaultValue: "Rejected")
        default: return status.capitalized
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField(String(localized: "peers.search.placeholder", defaultValue: "Search mentors, uni, country or language"), text: $searchText)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Picker(String(localized: "peers.filter.label", defaultValue: "Filter"), selection: $filter) {
                    ForEach(PeerFilter.allCases, id: \.self) { f in
                        Text(f.localizedTitle).tag(f)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("\(store.homeCountry) → \(store.universityUndecided ? store.targetCountry : store.targetUniversity)")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                    Spacer()
                    HStack(spacing: 4) {
                        Circle().fill(Color.crimzon.opacity(0.8)).frame(width: 6, height: 6)
                        let totalMentors = filteredPeers.count
                        let onlineMentors = routePeers.filter(\.isOnline).count
                        Text(String(localized: "peers.count_summary", defaultValue: "\(totalMentors) mentors · \(onlineMentors) accepting"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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
                            Text(String(localized: "peers.empty.title", defaultValue: "No mentors yet"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(String(localized: "peers.empty.subtitle", defaultValue: "Approved mentors from Supabase will appear here automatically."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .background(Color.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        ForEach(filteredPeers) { peer in
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                activeSheet = .detail(peer)
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack(alignment: .bottomTrailing) {
                                        if let url = SupabaseService.validatedAvatarURL(peer.avatarUrl) {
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
                                                .fill(Color.crimzon)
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
                                                Text(String(localized: "peers.badge.route_match", defaultValue: "Route Match"))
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
                                        Text(String(localized: "peers.aura_points", defaultValue: "\(peer.aura) Aura"))
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(Color.crimzon)
                                        Text(peer.isOnline
                                             ? String(localized: "mentor.status.online", defaultValue: "Accepting")
                                             : String(localized: "mentor.status.offline", defaultValue: "Not accepting"))
                                            .font(.caption2)
                                            .foregroundStyle(peer.isOnline ? Color.crimzon : .secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            let fallbackBio: String = {
                                if let uni = peer.targetUniversity {
                                    return String(localized: "peers.bio.fallback_uni", defaultValue: "Campus mentor at \(uni).")
                                }
                                return String(localized: "peers.bio.fallback", defaultValue: "Campus mentor on BTDT.")
                            }()
                            Text(peer.bio.isEmpty ? fallbackBio : peer.bio)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            let peerAllowsBooking = peer.acceptAsync
                            HStack(spacing: 8) {
                                Button(String(localized: "peers.action.message", defaultValue: "Message")) { openChat(with: peer) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                Button(peerAllowsBooking ? String(localized: "peers.action.book_session", defaultValue: "Book Session") : String(localized: "peers.action.paused", defaultValue: "Paused")) {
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
                        .background(Color.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }

                if !store.peerGroups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "peers.groups.header", defaultValue: "CAMPUS PEER GROUPS"))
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
                                        Button(String(localized: "peers.groups.re_request", defaultValue: "Re-request")) {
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
                                            Text(String(localized: "peers.groups.open", defaultValue: "Open Group"))
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Color.green.opacity(0.2), in: Capsule())
                                                .foregroundStyle(.green)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text(localizedMembershipStatus(m.status))
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.orange.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                } else if store.isAdmin || store.userRole == "admin" {
                                    Button {
                                        selectedGroup = group
                                    } label: {
                                        Text(String(localized: "peers.groups.moderate", defaultValue: "Moderate"))
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.crimzon.opacity(0.15), in: Capsule())
                                            .foregroundStyle(Color.crimzon)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Button(String(localized: "peers.groups.request_join", defaultValue: "Request Join")) {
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
                            .background(Color.cardSurface)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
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
            .padding(.bottom, 16)
        }
        .refreshable {
            await store.loadFromSupabase()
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
                    BookSessionSheet(mentor: mentor) { cleanTier, scheduledAt, slotLabel, topicNote in
                        let formattedSlot = BTDTStore.formatScheduledSlot(scheduledAt)
                        let displayDateLabel = (slotLabel.isEmpty || slotLabel == formattedSlot)
                            ? formattedSlot
                            : "\(formattedSlot) · \(slotLabel)"
                        if let mentorId = mentor.remoteId {
                            let duplicate = store.sessions.contains { existing in
                                guard existing.mentorId == mentorId,
                                      ["pending", "confirmed"].contains(existing.status.lowercased()) else {
                                    return false
                                }
                                if let existingDate = existing.scheduledAt,
                                   abs(existingDate.timeIntervalSince(scheduledAt)) < 60 {
                                    return true
                                }
                                return existing.dateLabel == displayDateLabel || existing.dateLabel == slotLabel
                            }
                            if duplicate {
                                throw NSError(domain: "BTDTBooking", code: 409, userInfo: [NSLocalizedDescriptionKey: "You already have an active booking with \(mentor.name) for this time slot."])
                            }
                            guard let created = try await SupabaseService.shared.createBooking(
                                mentorId: mentorId,
                                tier: cleanTier,
                                priceEur: 0,
                                scheduledAt: scheduledAt,
                                slotLabel: slotLabel,
                                notes: topicNote
                            ) else {
                                throw NSError(domain: "BTDTBooking", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unable to create booking. Please check your connection."])
                            }
                            let resolvedPrice = created.price_eur
                            let newSession = SessionBooking(
                                id: UUID(uuidString: created.id) ?? BTDTStore.deterministicUUID(seed: "session:\(created.id)"),
                                remoteId: created.id,
                                mentorId: mentorId,
                                peerName: mentor.name,
                                type: BTDTStore.formatTierWithPrice(tier: cleanTier, priceEur: resolvedPrice),
                                dateLabel: displayDateLabel,
                                scheduledAt: scheduledAt,
                                topic: topicNote,
                                priceEur: resolvedPrice,
                                status: "Pending"
                            )
                            store.sessions.insert(newSession, at: 0)
                        } else {
                            let newSession = SessionBooking(
                                peerName: mentor.name,
                                type: BTDTStore.formatTierWithPrice(tier: cleanTier, priceEur: 0),
                                dateLabel: displayDateLabel,
                                scheduledAt: scheduledAt,
                                topic: topicNote,
                                priceEur: 0,
                                status: "Pending"
                            )
                            store.sessions.insert(newSession, at: 0)
                        }
                        activeSheet = nil
                        store.selectedTab = 4
                    }
                }
            }
            .sheet(item: $selectedGroup) { group in
                let isApprovedMember = store.myGroupMemberships.contains {
                    $0.group_id == group.id && $0.status == "approved"
                }
                let isAdmin = store.isAdmin || store.userRole == "admin"
                PeerGroupChatSheet(group: group, canSend: isApprovedMember, isAdmin: isAdmin)
            }
    }
}

private struct MentorDetailSheet: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    let mentor: Peer
    let onMessage: () -> Void
    let onBook: () -> Void

    private var cleanedHomeCountry: String? {
        let s = mentor.homeCountry?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    private var cleanedTargetUniversity: String? {
        let s = mentor.targetUniversity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    private var cleanedTargetCountry: String? {
        let s = mentor.targetCountry?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? nil : s
    }

    private var campusRouteHeadline: String? {
        switch (cleanedHomeCountry, cleanedTargetUniversity, cleanedTargetCountry) {
        case let (home?, uni?, _):
            return "\(home) → \(uni)"
        case let (nil, uni?, _):
            return uni
        case let (home?, nil, country?):
            return "\(home) → \(country)"
        case let (nil, nil, country?):
            return country
        case let (home?, nil, nil):
            return home
        case (nil, nil, nil):
            return nil
        }
    }

    private var campusCountrySubtitle: String? {
        guard let uni = cleanedTargetUniversity,
              let country = cleanedTargetCountry,
              !uni.localizedCaseInsensitiveContains(country) else {
            return nil
        }
        return country
    }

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
                            Text(String(localized: "peers.aura_points", defaultValue: "\(mentor.aura) Aura"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        Spacer()
                    }

                    if let routeHeadline = campusRouteHeadline {
                        HStack(spacing: 10) {
                            Image(systemName: "graduationcap.fill")
                                .font(.subheadline)
                                .foregroundStyle(Color.crimzon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(routeHeadline)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let country = campusCountrySubtitle {
                                    Text(country)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "peers.detail.about", defaultValue: "ABOUT"))
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        let fallbackBio: String = {
                            if let uni = cleanedTargetUniversity {
                                return String(localized: "peers.bio.fallback_uni", defaultValue: "Campus mentor at \(uni).")
                            }
                            return String(localized: "peers.bio.fallback", defaultValue: "Campus mentor on BTDT.")
                        }()
                        Text(mentor.bio.isEmpty ? fallbackBio : mentor.bio)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "peers.detail.languages_availability", defaultValue: "LANGUAGES & AVAILABILITY"))
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(mentor.languages.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold))
                        if let summary = BTDTStore.convertedAvailabilitySummary(
                            daysLabel: mentor.availableDaysLabel,
                            start: mentor.availableStart,
                            end: mentor.availableEnd,
                            mentorTzId: mentor.availableTz
                        ) {
                            Text(summary.studentLine)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                            if let mentorLine = summary.mentorLine {
                                Text(mentorLine)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(mentor.isOnline
                             ? String(localized: "presence.online_now", defaultValue: "Accepting messages")
                             : String(localized: "presence.not_accepting", defaultValue: "Not accepting messages"))
                            .font(.caption)
                            .foregroundStyle(mentor.isOnline ? Color.crimzon : .secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    HStack(spacing: 12) {
                        let mentorAcceptsAny = mentor.acceptAsync
                        Button(action: onMessage) {
                            Text(String(localized: "peers.action.message", defaultValue: "Message"))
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
                            Text(mentorAcceptsAny ? String(localized: "peers.action.book_session", defaultValue: "Book Session") : String(localized: "peers.action.bookings_paused", defaultValue: "Bookings Paused"))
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
            .navigationTitle(String(localized: "peers.detail.nav_title", defaultValue: "Mentor Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { dismiss() }.foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct BookSessionSheet: View {
    private func localizedTierLabel(_ tier: String) -> String {
        switch tier {
        case "Async Q&A": return String(localized: "service.async.title", defaultValue: "Async Q&A")
        case "1-on-1 Video Call": return String(localized: "service.call.title", defaultValue: "1-on-1 Video Call")
        case "Airport Concierge": return String(localized: "service.concierge.title", defaultValue: "Airport Concierge")
        default: return tier
        }
    }
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    let mentor: Peer
    let onConfirm: (String, Date, String, String) async throws -> Void

    @State private var selectedTier = ""
    @State private var selectedSlotLabel = ""
    @State private var useCustomDate = false
    @State private var customDate: Date = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
    @State private var topicNote = ""
    @State private var isBooking = false
    @State private var bookingError: String? = nil
    @State private var blockedWarning: String? = nil
    @State private var mentorBusySlots: [DateInterval] = []

    private var tiers: [String] {
        mentor.acceptAsync ? ["Async Q&A"] : []
    }

    private var slotOptions: [BookableSlotOption] {
        BTDTStore.upcomingSlotOptions(
            daysLabel: mentor.availableDaysLabel,
            start: mentor.availableStart,
            end: mentor.availableEnd,
            mentorTzId: mentor.availableTz,
            limit: 2,
            busyIntervals: mentorBusySlots
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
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
                        Text(String(localized: "booking.free_beta_badge", defaultValue: "Free Beta"))
                            .font(.caption2.monospaced().weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.14))
                            .foregroundStyle(.green)
                            .clipShape(Capsule())
                    }

                    if tiers.isEmpty {
                        Text(String(localized: "booking.not_accepting", defaultValue: "This mentor is currently not accepting new bookings."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "booking.section.session_type", defaultValue: "SESSION TYPE"))
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(.secondary)
                            ForEach(tiers, id: \.self) { tier in
                                let selected = selectedTier == tier
                                Button { selectedTier = tier } label: {
                                    HStack {
                                        Text(localizedTierLabel(tier)).font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(String(localized: "service.free_beta", defaultValue: "Free (Beta)"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.green)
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
                            Text(String(localized: "booking.section.time_slot", defaultValue: "TIME SLOT"))
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(.secondary)
                            VStack(spacing: 8) {
                                ForEach(slotOptions) { option in
                                    let selected = !useCustomDate && selectedSlotLabel == option.label
                                    Button {
                                        useCustomDate = false
                                        selectedSlotLabel = option.label
                                    } label: {
                                        HStack {
                                            Image(systemName: "calendar.badge.clock")
                                                .font(.caption)
                                            Text(option.label)
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.8)
                                            Spacer()
                                            if selected {
                                                Image(systemName: "checkmark.circle.fill")
                                            }
                                        }
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 12)
                                        .background(selected ? Color.crimzon : Color.cardSurface)
                                        .foregroundStyle(selected ? .white : .primary)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? Color.crimzon : Color.surfaceBorder, lineWidth: 0.8))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    useCustomDate = true
                                } label: {
                                    HStack {
                                        Image(systemName: "clock.badge.checkmark")
                                            .font(.caption)
                                        let formattedCustom = BTDTStore.formatScheduledSlot(customDate)
                                        Text(useCustomDate
                                             ? String(localized: "booking.slot.custom_selected", defaultValue: "Custom · \(formattedCustom)")
                                             : String(localized: "booking.slot.pick_custom", defaultValue: "Pick Custom Date & Time"))
                                            .font(.caption.weight(.semibold))
                                        Spacer()
                                        if useCustomDate {
                                            Image(systemName: "checkmark.circle.fill")
                                        }
                                    }
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 12)
                                    .background(useCustomDate ? Color.crimzon : Color.cardSurface)
                                    .foregroundStyle(useCustomDate ? .white : .primary)
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(useCustomDate ? Color.crimzon : Color.surfaceBorder, lineWidth: 0.8))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                if useCustomDate {
                                    DatePicker(
                                        String(localized: "booking.slot.session_start", defaultValue: "Session start"),
                                        selection: $customDate,
                                        in: Date().addingTimeInterval(1800)...,
                                        displayedComponents: [.date, .hourAndMinute]
                                    )
                                    .datePickerStyle(.compact)
                                    .font(.caption.weight(.semibold))
                                    .tint(Color.crimzon)
                                    .padding(10)
                                    .background(Color.cardSurface)
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "booking.section.topic", defaultValue: "TOPIC / QUESTION"))
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "booking.field.topic_placeholder", defaultValue: "What would you like help with? (e.g., visa docs, dorms, course selection)"), text: $topicNote, axis: .vertical)
                                .lineLimit(2...4)
                                .font(.subheadline)
                                .padding(12)
                                .background(Color.cardSurface)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }

                    if let warning = blockedWarning {
                        HStack(spacing: 6) {
                            Image(systemName: "shield.lefthalf.filled")
                            Text(warning)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let bookingError {
                        Text(bookingError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }

                    Button {
                        guard !isBooking, !tiers.isEmpty else { return }
                        let trimmedTopic = topicNote.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmedTopic.isEmpty else {
                            blockedWarning = nil
                            bookingError = String(localized: "booking.error.empty_topic", defaultValue: "Please enter a topic or question so your mentor can prepare.")
                            return
                        }
                        let chosenTier = selectedTier.isEmpty ? (tiers.first ?? "Async Q&A") : selectedTier
                        let chosenDate: Date
                        let chosenSlotLabel: String
                        if useCustomDate {
                            chosenDate = customDate
                            chosenSlotLabel = BTDTStore.formatScheduledSlot(customDate)
                        } else if let picked = slotOptions.first(where: { $0.label == selectedSlotLabel }) ?? slotOptions.first {
                            chosenDate = picked.startDate
                            chosenSlotLabel = picked.label
                        } else {
                            chosenDate = customDate
                            chosenSlotLabel = BTDTStore.formatScheduledSlot(customDate)
                        }
                        blockedWarning = nil
                        bookingError = nil
                        isBooking = true
                        Task {
                            defer { isBooking = false }
                            do {
                                try await onConfirm(chosenTier, chosenDate, chosenSlotLabel, trimmedTopic)
                            } catch let modError as ChatModerationError {
                                blockedWarning = modError.localizedDescription
                            } catch {
                                bookingError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            if isBooking { ProgressView().tint(.white) }
                            Text(isBooking
                                 ? String(localized: "booking.action.booking", defaultValue: "Booking...")
                                 : String(localized: "booking.action.confirm_beta", defaultValue: "Request Free Beta Session"))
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
            }
            .background(AltiqBackground())
            .navigationTitle(String(localized: "peers.action.book_session", defaultValue: "Book Session"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }.foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .onAppear {
                if selectedTier.isEmpty || !tiers.contains(selectedTier) {
                    selectedTier = tiers.first ?? ""
                }
                if selectedSlotLabel.isEmpty {
                    selectedSlotLabel = slotOptions.first?.label ?? ""
                }
            }
            .task(id: mentor.remoteId) {
                guard mentor.calendarConnected, let mentorId = mentor.remoteId else { return }
                if let busy = try? await SupabaseService.shared.fetchMentorBusySlots(mentorId: mentorId) {
                    mentorBusySlots = busy
                    if !slotOptions.contains(where: { $0.label == selectedSlotLabel }) {
                        selectedSlotLabel = slotOptions.first?.label ?? ""
                    }
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.light)
    }
}

private enum PeerGroupTab: String, CaseIterable {
    case chat = "Chat"
    case members = "Members"
}

struct PeerGroupChatSheet: View {
    let group: RemotePeerGroup
    let canSend: Bool
    let isAdmin: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: PeerGroupTab = .chat
    @State private var messages: [RemotePeerGroupMessage] = []
    @State private var members: [RemotePeerGroupMember] = []
    @State private var draft = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var blockedWarning: String? = nil
    @State private var errorMessage: String? = nil
    @State private var infoBanner: String? = nil
    @State private var lastGroupActivity = Date()
    @State private var isPollingMessages = false
    @State private var pollCycleCount = 0

    private var currentUserId: String? {
        SupabaseService.shared.currentUserId
    }

    private func formatTimestamp(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = withFrac.date(from: iso) ?? plain.date(from: iso) else { return "" }
        let out = DateFormatter()
        out.timeStyle = .short
        out.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        return out.string(from: date)
    }

    private func loadAll(showSpinner: Bool = false) async {
        if showSpinner { isLoading = true }
        defer { isLoading = false }
        do {
            async let fetchedMessages = SupabaseService.shared.fetchPeerGroupMessages(groupId: group.id)
            async let fetchedMembers = SupabaseService.shared.fetchPeerGroupMembers(groupId: group.id)
            let (msgs, mems) = try await (fetchedMessages, fetchedMembers)
            if msgs.count != messages.count || msgs.last?.id != messages.last?.id {
                lastGroupActivity = Date()
            }
            messages = msgs
            members = mems
            pollCycleCount = 0
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMembers() async {
        do {
            members = try await SupabaseService.shared.fetchPeerGroupMembers(groupId: group.id)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pollMessages() async {
        guard !isPollingMessages else { return }
        isPollingMessages = true
        defer { isPollingMessages = false }

        pollCycleCount += 1
        let shouldReconcile = pollCycleCount % 10 == 0 || messages.last?.created_at == nil

        do {
            if shouldReconcile {
                let msgs = try await SupabaseService.shared.fetchPeerGroupMessages(groupId: group.id)
                if msgs.count != messages.count || msgs.last?.id != messages.last?.id {
                    lastGroupActivity = Date()
                }
                messages = msgs
            } else if let last = messages.last, let lastCreatedAt = last.created_at {
                let delta = try await SupabaseService.shared.fetchPeerGroupMessages(
                    groupId: group.id,
                    afterCreatedAt: lastCreatedAt,
                    afterId: last.id
                )
                if !delta.isEmpty {
                    let existingIds = Set(messages.map(\.id))
                    let newMsgs = delta.filter { !existingIds.contains($0.id) }
                    if !newMsgs.isEmpty {
                        messages.append(contentsOf: newMsgs)
                        lastGroupActivity = Date()
                    }
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func sendMessage() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        blockedWarning = nil
        errorMessage = nil
        lastGroupActivity = Date()
        isSending = true
        draft = ""
        Task {
            defer { isSending = false }
            do {
                if let created = try await SupabaseService.shared.sendPeerGroupMessage(groupId: group.id, content: trimmed) {
                    if !messages.contains(where: { $0.id == created.id }) {
                        messages.append(created)
                    }
                } else {
                    await loadAll()
                }
            } catch let modError as ChatModerationError {
                if draft.isEmpty { draft = trimmed }
                blockedWarning = modError.localizedDescription
            } catch {
                if draft.isEmpty { draft = trimmed }
                errorMessage = String(localized: "peers.group_chat.error.send", defaultValue: "Could not send message: \(error.localizedDescription)")
            }
        }
    }

    private func reportMessage(_ msg: RemotePeerGroupMessage) {
        Task {
            do {
                try await SupabaseService.shared.reportPeerGroupMessage(messageId: msg.id)
                infoBanner = String(localized: "peers.group_chat.info.reported", defaultValue: "Message reported to admins.")
                await loadAll()
            } catch {
                errorMessage = String(localized: "peers.group_chat.error.report", defaultValue: "Could not report message: \(error.localizedDescription)")
            }
        }
    }

    private func deleteMessage(_ msg: RemotePeerGroupMessage) {
        Task {
            do {
                try await SupabaseService.shared.deletePeerGroupMessage(messageId: msg.id)
                messages.removeAll { $0.id == msg.id }
                infoBanner = String(localized: "peers.group_chat.info.deleted", defaultValue: "Message deleted.")
            } catch {
                errorMessage = String(localized: "peers.group_chat.error.delete", defaultValue: "Could not delete message: \(error.localizedDescription)")
            }
        }
    }

    private func dismissReports(for msg: RemotePeerGroupMessage) {
        Task {
            do {
                try await SupabaseService.shared.dismissPeerGroupMessageReports(messageId: msg.id)
                infoBanner = String(localized: "peers.group_chat.info.reports_cleared", defaultValue: "Reports cleared.")
                await loadAll()
            } catch {
                errorMessage = String(localized: "peers.group_chat.error.clear_reports", defaultValue: "Could not clear reports: \(error.localizedDescription)")
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text("\(group.home_country) → \(group.university)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.crimzon)

                    Picker(String(localized: "peers.group_chat.view_picker", defaultValue: "View"), selection: $selectedTab) {
                        Text(String(localized: "tab.chat", defaultValue: "Chat")).tag(PeerGroupTab.chat)
                        let memberCount = members.count
                        Text(String(localized: "peers.group_chat.members_tab", defaultValue: "Members (\(memberCount))")).tag(PeerGroupTab.members)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                if let infoBanner {
                    HStack {
                        Text(infoBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(String(localized: "common.ok", defaultValue: "OK")) { self.infoBanner = nil }
                            .font(.caption2.bold())
                            .foregroundStyle(Color.crimzon)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }

                if selectedTab == .chat {
                    chatContent
                } else {
                    membersContent
                }
            }
            .background(AltiqBackground())
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await loadAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(Color.crimzon)
                    }
                }
                .hideGlassBackground()

                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { dismiss() }
                        .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .task(id: group.id) {
                await loadAll(showSpinner: true)
                while !Task.isCancelled {
                    let isActive = selectedTab == .chat
                        && (!draft.isEmpty || Date().timeIntervalSince(lastGroupActivity) < 20)
                    let delay: Double = isActive ? 2.5 : 8.0
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { break }
                    await pollMessages()
                }
            }
            .onChange(of: selectedTab) { _, newTab in
                if newTab == .members {
                    Task { await loadMembers() }
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.light)
    }

    private var chatContent: some View {
        VStack(spacing: 0) {
            Text(String(localized: "peers.group_chat.safe_banner", defaultValue: "Safe-Chat active · Phone numbers, emails & links are blocked. Long-press a message to report."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    if isLoading && messages.isEmpty {
                        ProgressView()
                            .padding(.top, 40)
                    } else if messages.isEmpty {
                        Text(String(localized: "peers.group_chat.empty", defaultValue: "No messages yet. Say hello to your campus peers."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                            .padding(.horizontal, 24)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(messages) { msg in
                                messageBubble(msg)
                                    .id(msg.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
                .refreshable {
                    await loadAll()
                }
                .onChange(of: messages.count) { _, _ in
                    if let lastId = messages.last?.id {
                        withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                    }
                }
            }

            if let warning = blockedWarning {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                    Text(warning)
                }
                .font(.caption)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.08))
            }

            if canSend {
                HStack(spacing: 8) {
                    TextField(String(localized: "peers.group_chat.input_placeholder", defaultValue: "Message \(group.name)..."), text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Button(action: sendMessage) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(
                                draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending
                                ? Color.secondary.opacity(0.4)
                                : Color.crimzon
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            } else if isAdmin {
                Text(String(localized: "peers.group_chat.admin_notice", defaultValue: "Admin moderation view · Long-press any message to delete or clear reports."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(.ultraThinMaterial)
            }
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: RemotePeerGroupMessage) -> some View {
        let isMe = msg.sender_id == currentUserId
        let reportedByMe = (msg.reports ?? []).contains { $0.reporter_id == currentUserId }

        HStack {
            if isMe { Spacer(minLength: 44) }

            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                if !isMe {
                    HStack(spacing: 6) {
                        Text(msg.senderName)
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                        if let role = msg.sender?.role, role == "mentor" || role == "admin" {
                            Text(role == "mentor" ? String(localized: "role.mentor", defaultValue: "Mentor") : String(localized: "tab.admin", defaultValue: "Admin"))
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.crimzon.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.crimzon)
                        }
                    }
                }

                Text(msg.content)
                    .font(.subheadline)
                    .foregroundStyle(isMe ? .white : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(isMe ? Color.crimzon : Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                isAdmin && msg.reportCount > 0 ? Color.orange : Color.black.opacity(0.06),
                                lineWidth: isAdmin && msg.reportCount > 0 ? 1.5 : 0.5
                            )
                    )
                    .contextMenu {
                        if canSend && !isMe {
                            Button {
                                reportMessage(msg)
                            } label: {
                                Label(reportedByMe
                                      ? String(localized: "peers.group_chat.already_reported", defaultValue: "Already Reported")
                                      : String(localized: "peers.group_chat.report_message", defaultValue: "Report Message"), systemImage: "flag")
                            }
                            .disabled(reportedByMe)
                        }
                        if isAdmin && msg.reportCount > 0 {
                            Button {
                                dismissReports(for: msg)
                            } label: {
                                Label(String(localized: "peers.group_chat.dismiss_reports", defaultValue: "Dismiss Reports (\(msg.reportCount))"), systemImage: "checkmark.shield")
                            }
                        }
                        if isAdmin {
                            Button(role: .destructive) {
                                deleteMessage(msg)
                            } label: {
                                Label(String(localized: "peers.group_chat.delete_message", defaultValue: "Delete Message"), systemImage: "trash")
                            }
                        }
                    }

                HStack(spacing: 6) {
                    let ts = formatTimestamp(msg.created_at)
                    if !ts.isEmpty {
                        Text(ts)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if isAdmin && msg.reportCount > 0 {
                        Label(String(localized: "peers.group_chat.reported_count", defaultValue: "Reported (\(msg.reportCount))"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                    } else if reportedByMe {
                        Text(String(localized: "peers.group_chat.reported", defaultValue: "Reported"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if !isMe { Spacer(minLength: 44) }
        }
    }

    private var membersContent: some View {
        ScrollView {
            if isLoading && members.isEmpty {
                ProgressView()
                    .padding(.top, 40)
            } else if members.isEmpty {
                Text(String(localized: "peers.group_chat.members_empty", defaultValue: "No approved members yet."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 40)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(members) { item in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color.crimzon.opacity(0.14))
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Text(String(item.displayName.prefix(1)).uppercased())
                                        .font(.subheadline.bold())
                                        .foregroundStyle(Color.crimzon)
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if item.user_id == currentUserId {
                                        Text(String(localized: "common.you", defaultValue: "You"))
                                            .font(.caption2.bold())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let country = item.member?.home_country, !country.isEmpty {
                                    Text(country)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Text(item.roleLabel)
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.06), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(14)
            }
        }
        .refreshable {
            await loadMembers()
        }
    }
}
