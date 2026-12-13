import SwiftUI
import PhotosUI

struct MentorHeaderBar: View {
    @EnvironmentObject var store: BTDTStore
    @State private var showNotifications = false
    @State private var isUpdatingStatus = false
    @State private var statusToggleError: String? = nil

    private var unreadCount: Int {
        store.mentorRequests.filter { $0.status == "pending" }.count
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    store.mentorTab = 0
                }
            } label: {
                HStack(spacing: 8) {
                    BTDTLogoMark(size: 20)
                    Text("BTDT")
                        .font(.title3.bold())
                        .foregroundStyle(.primary)
                    Text("MENTOR")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.crimzon)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                guard !isUpdatingStatus else { return }
                let previous = store.isMentorOnline
                let prevLastOnline = store.lastOnlineDate
                let next = !previous
                let offlineStamp: Date? = next ? nil : Date()
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.isMentorOnline = next
                    if let offlineStamp { store.lastOnlineDate = offlineStamp }
                }
                isUpdatingStatus = true
                Task {
                    defer { isUpdatingStatus = false }
                    do {
                        try await SupabaseService.shared.saveProfileDetails(
                            isOnline: next,
                            lastOnlineAt: offlineStamp.map { BTDTStore.iso8601String(from: $0) }
                        )
                    } catch {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.isMentorOnline = previous
                            store.lastOnlineDate = prevLastOnline
                        }
                        statusToggleError = "Could not update online status: \(error.localizedDescription)"
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(store.isMentorOnline ? Color.green : Color.red)
                        .frame(width: 7, height: 7)
                    Text(store.isMentorOnline ? "Online" : "Offline")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(store.isMentorOnline ? .green : .red)
                }
            }
            .buttonStyle(.plain)
            .disabled(isUpdatingStatus)

            Button {
                showNotifications = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "bell.fill")
                        .font(.caption.weight(.semibold))
                    if unreadCount > 0 {
                        Text("\(unreadCount)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                    }
                }
                .foregroundStyle(unreadCount > 0 ? Color.crimzon : .primary)
            }
            .buttonStyle(.plain)

            if store.mentorTab == 3 {
                Button("Sign Out", role: .destructive) { store.signOut() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .sheet(isPresented: $showNotifications) {
            NavigationStack {
                List {
                    Section("Notifications") {
                        if store.mentorRequests.isEmpty {
                            Text("No notifications yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(store.mentorRequests) { req in
                            Button {
                                showNotifications = false
                                store.mentorTab = 1
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: req.status == "pending" ? "bell.badge.fill" : "checkmark.circle.fill")
                                        .foregroundStyle(req.status == "pending" ? Color.crimzon : .green)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(req.studentName) · \(req.tier)")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(req.slotLabel.isEmpty ? req.topic : "\(req.slotLabel) · \(req.topic)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(AltiqBackground())
                .navigationTitle("Notifications")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showNotifications = false }
                            .foregroundStyle(Color.crimzon)
                    }
                    .hideGlassBackground()
                }
            }
            .presentationDetents([.medium])
            .preferredColorScheme(.light)
        }
        .alert("Status Update Failed", isPresented: Binding(get: { statusToggleError != nil }, set: { if !$0 { statusToggleError = nil } })) {
            Button("OK", role: .cancel) { statusToggleError = nil }
        } message: {
            Text(statusToggleError ?? "")
        }
    }
}

struct MentorVerificationCard: View {
    @EnvironmentObject var store: BTDTStore
    @State private var eduEmail = ""
    @State private var isSavingEmail = false
    @State private var idUploaded = false
    @State private var selectedIDItem: PhotosPickerItem?
    @State private var statusText: String?

    private var isAdminApproved: Bool {
        store.accountStatus == "approved" || store.mentorVerified
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    isAdminApproved ? "Verified Mentor" : (idUploaded ? "Student ID Under Admin Review" : "Verify via Student ID"),
                    systemImage: isAdminApproved ? "checkmark.seal.fill" : (idUploaded ? "clock.badge.checkmark" : "shield.checkerboard")
                )
                .font(.headline)
                .foregroundStyle(isAdminApproved ? .green : Color.crimzon)
                Spacer()
                if isAdminApproved {
                    Text("ACTIVE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundStyle(.green)
                } else if idUploaded {
                    Text("IN REVIEW")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }

            if !isAdminApproved {
                Text("Upload your Student ID card for manual Admin review to unlock your Verified Mentor badge. Optionally save your university email below to assist review (email is not verified automatically).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                PhotosPicker(selection: $selectedIDItem, matching: .images) {
                    HStack {
                        Image(systemName: idUploaded ? "checkmark.circle.fill" : "doc.badge.plus")
                        Text(idUploaded ? "Student ID Uploaded — Pending Admin Review" : "Upload Student ID Card for Admin Review")
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(idUploaded ? Color.green.opacity(0.14) : Color.crimzon.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(idUploaded ? .green : Color.crimzon)
                }
                .onChange(of: selectedIDItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        defer { selectedIDItem = nil }
                        do {
                            if let data = try await newItem.loadTransferable(type: Data.self) {
                                if SupabaseConfig.isConfigured {
                                    if let uploadedUrl = try await SupabaseService.shared.uploadStudentID(imageData: data) {
                                        store.studentIdUrl = uploadedUrl
                                        idUploaded = true
                                        statusText = "Student ID uploaded for manual Admin review."
                                    } else {
                                        statusText = "Could not upload Student ID. Please try again."
                                    }
                                } else {
                                    idUploaded = true
                                    statusText = "Student ID staged for manual Admin review."
                                }
                            }
                        } catch {
                            statusText = error.localizedDescription
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("University email (optional, for Admin review)", text: $eduEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .padding(10)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

                    Button(isSavingEmail ? "Saving..." : "Save Email") {
                        let cleanEdu = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard MentorVerifyView.isAcademicEmail(cleanEdu) else {
                            statusText = "Unrecognized academic domain — upload your Student ID above for manual Admin review."
                            return
                        }
                        guard !isSavingEmail else { return }
                        isSavingEmail = true
                        Task {
                            defer { isSavingEmail = false }
                            do {
                                try await SupabaseService.shared.saveAcademicEmailForReview(eduEmail: cleanEdu)
                                store.mentorEduEmail = cleanEdu
                                statusText = "University email saved for manual Admin review (not email-verified)."
                            } catch {
                                statusText = error.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.crimzon)
                    .disabled(isSavingEmail || eduEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.surfaceBorder, lineWidth: 0.8))
        .onAppear {
            if eduEmail.isEmpty, !store.mentorEduEmail.isEmpty {
                eduEmail = store.mentorEduEmail
            }
            if !(store.studentIdUrl ?? "").isEmpty {
                idUploaded = true
            }
        }
        .onChange(of: store.studentIdUrl) { _, newUrl in
            if !(newUrl ?? "").isEmpty {
                idUploaded = true
            }
        }
    }
}

struct MentorView: View {
    @EnvironmentObject var store: BTDTStore

    private var tabs: [TopTabItem] {
        [
            TopTabItem(id: 0, title: "Chat", icon: "bubble.left.and.bubble.right.fill", showBadge: store.mentorThreads.contains(where: \.unread)),
            TopTabItem(id: 1, title: "Requests", icon: "tray.full.fill"),
            TopTabItem(id: 2, title: "Earnings", icon: "eurosign.circle.fill"),
            TopTabItem(id: 3, title: "Profile", icon: "person.crop.circle.fill")
        ]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AltiqBackground()

                Group {
                    switch store.mentorTab {
                    case 0: MentorMenteesTab()
                    case 1: MentorRequestsTab()
                    case 2: MentorEarningsTab()
                    default: MentorProfileTab()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !store.isInChatThread {
                        VStack(spacing: 0) {
                            MentorHeaderBar()
                            TopTabStripView(
                                items: tabs,
                                selection: Binding(
                                    get: { store.mentorTab },
                                    set: { newVal in
                                        store.isInChatThread = false
                                        store.mentorTab = newVal
                                    }
                                )
                            )
                        }
                        .padding(.bottom, 6)
                        .modifier(BlendedTopHeaderBackdrop())
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(.crimzon)
        .preferredColorScheme(.light)
    }
}

private struct MentorRequestsTab: View {
    @EnvironmentObject var store: BTDTStore
    @State private var filter = "All"
    @State private var requestError: String? = nil
    @State private var processingRequestId: String? = nil
    private let filters = ["All", "Pending", "Accepted", "Completed"]

    private var visibleRequests: [MentorRequest] {
        store.mentorRequests.filter { req in
            switch filter {
            case "Pending": return req.status == "pending"
            case "Accepted": return req.status == "accepted"
            case "Completed": return req.status == "completed"
            default: return true
            }
        }
    }

    private func iconForStatus(_ status: String) -> String {
        switch status {
        case "accepted", "completed": return "checkmark.circle.fill"
        case "declined", "cancelled": return "xmark.circle.fill"
        default: return "clock"
        }
    }

    private func openChat(for req: MentorRequest) {
        func existing() -> ChatThread? {
            store.mentorThreads.first(where: { $0.peer.remoteId != nil && $0.peer.remoteId == req.studentId })
        }
        if let t = existing() {
            store.activeThreadId = t.id
            store.mentorTab = 0
            return
        }
        guard let sId = req.studentId, let mId = SupabaseService.shared.currentUserId else {
            requestError = "Could not open chat: student profile unavailable."
            return
        }
        requestError = nil
        Task {
            do {
                _ = try await SupabaseService.shared.createOrGetThread(studentId: sId, mentorId: mId)
                await store.loadFromSupabase()
                if let t = existing() {
                    store.activeThreadId = t.id
                    store.mentorTab = 0
                } else {
                    requestError = "Could not open chat. Please try again."
                }
            } catch {
                requestError = "Could not open chat: \(error.localizedDescription)"
            }
        }
    }

    private func updateRequestStatus(_ req: MentorRequest, newLocal: String, newRemote: String, createThread: Bool = false) {
        guard let idx = store.mentorRequests.firstIndex(where: { $0.id == req.id }) else { return }
        let prev = store.mentorRequests[idx].status
        requestError = nil
        withAnimation(.spring(response: 0.25)) {
            store.mentorRequests[idx].status = newLocal
        }
        guard let rid = req.remoteId else { return }
        processingRequestId = rid
        let sId = req.studentId
        Task {
            defer { processingRequestId = nil }
            do {
                try await SupabaseService.shared.updateBookingStatus(id: rid, status: newRemote)
                if createThread, let sId, let mId = SupabaseService.shared.currentUserId {
                    _ = try await SupabaseService.shared.createOrGetThread(studentId: sId, mentorId: mId)
                    await store.loadFromSupabase()
                }
            } catch {
                if let rIdx = store.mentorRequests.firstIndex(where: { $0.id == req.id }) {
                    store.mentorRequests[rIdx].status = prev
                }
                requestError = "Could not update booking: \(error.localizedDescription)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                    if store.accountStatus == "pending" {
                        HStack(spacing: 8) {
                            Image(systemName: "clock.badge.exclamationmark")
                                .foregroundStyle(.orange)
                            Text("Pending Admin Review — your mentor profile becomes visible to students once approved.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    }
                    MentorVerificationCard()
                    // Minimal Altiq Filter Bar
                    HStack(spacing: 8) {
                        ForEach(filters, id: \.self) { item in
                            let active = filter == item
                            Button(item) {
                                withAnimation(.easeInOut(duration: 0.18)) { filter = item }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(active ? Color.crimzon : Color.cardSurface)
                            .foregroundStyle(active ? .white : .secondary)
                            .overlay(Capsule().stroke(active ? Color.crimzon : Color.surfaceBorder, lineWidth: 0.8))
                            .clipShape(Capsule())
                        }
                        Spacer()
                    }
                    .padding(.top, 4)

                    if let requestError {
                        Text(requestError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }

                    if visibleRequests.isEmpty {
                        Text("No booking requests yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(24)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    ForEach(visibleRequests) { req in
                        VStack(alignment: .leading, spacing: 14) {
                            // Top Boarding-Pass Row: Avatar + Name + Price
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(Color.crimzon.opacity(0.18))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Text(String(req.studentName.prefix(1)))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(Color.crimzon)
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(req.studentName)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(req.route.uppercased())
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .tracking(0.6)
                                        .foregroundStyle(Color.crimzon)
                                }

                                Spacer()

                                Text(req.tier)
                                    .font(.caption.monospaced().weight(.bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.06))
                                    .foregroundStyle(.primary)
                                    .clipShape(Capsule())
                            }

                            // Ticket-stub dashed divider
                            Rectangle()
                                .fill(Color.clear)
                                .frame(height: 1)
                                .overlay(
                                    Rectangle()
                                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                        .foregroundStyle(Color.black.opacity(0.12))
                                )

                            // Topic + Requested Slot
                            VStack(alignment: .leading, spacing: 6) {
                                if !req.slotLabel.isEmpty {
                                    Label(req.slotLabel, systemImage: "calendar.badge.clock")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.crimzon)
                                }
                                Text("“\(req.topic)”")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Label(req.status.capitalized, systemImage: iconForStatus(req.status))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            // Editorial Action Row
                            if req.status == "pending" {
                                HStack {
                                    Button {
                                        updateRequestStatus(req, newLocal: "declined", newRemote: "cancelled")
                                    } label: {
                                        Text("Decline")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(processingRequestId == req.remoteId)

                                    Spacer()

                                    Button {
                                        updateRequestStatus(req, newLocal: "accepted", newRemote: "confirmed", createThread: true)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("Accept")
                                            Image(systemName: "arrow.right")
                                                .font(.caption2.weight(.bold))
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 8)
                                        .background(Color.crimzon)
                                        .foregroundStyle(.white)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(processingRequestId == req.remoteId)
                                }
                            } else if req.status == "accepted" {
                                HStack(spacing: 8) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 7, height: 7)
                                        Text("Accepted")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                    Spacer()
                                    Button("Open Chat") {
                                        openChat(for: req)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.crimzon.opacity(0.16))
                                    .foregroundStyle(Color.crimzon)
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)

                                    Button("Mark Completed") {
                                        updateRequestStatus(req, newLocal: "completed", newRemote: "completed")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.green.opacity(0.2))
                                    .foregroundStyle(.green)
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                    .disabled(processingRequestId == req.remoteId)
                                }
                            } else {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(req.status == "completed" ? Color.green : Color.secondary)
                                        .frame(width: 7, height: 7)
                                    Text(req.status == "completed" ? (req.priceEur > 0 ? "Completed · Added to Earnings" : "Completed · Verified Session") : req.status.capitalized)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(req.status == "completed" ? .green : .secondary)
                                }
                            }
                        }
                        .padding(16)
                        .background(Color.cardSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color.surfaceBorder, lineWidth: 0.75)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            .padding(.horizontal)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
        .refreshable {
            await store.loadFromSupabase()
        }
    }
}

private struct MentorMenteesTab: View {
    @EnvironmentObject var store: BTDTStore
    @State private var showChecklistSheet = false
    @State private var checklistPhase: KitPhase = .preArrival
    @State private var checklistRecipient = ""
    @State private var checklistTitle = ""
    @State private var checklistNote = ""
    @State private var isSendingChecklist = false
    @State private var checklistError: String? = nil

    private var menteeOptions: [(String, String)] {
        var seen: Set<String> = []
        var options: [(String, String)] = []
        for t in store.mentorThreads {
            let key = t.peer.remoteId ?? t.peer.name
            if seen.insert(key).inserted {
                options.append((t.peer.name, key))
            }
        }
        for r in store.mentorRequests where r.status != "declined" && r.status != "cancelled" {
            if let sId = r.studentId, seen.insert(sId).inserted {
                options.append((r.studentName, sId))
            }
        }
        return options
    }

    private func deleteAssignedTask(_ task: KitTask) {
        let removed = task
        store.mentorAssignedTasks.removeAll { $0.id == task.id }
        Task {
            do {
                try await SupabaseService.shared.deleteKitTask(id: removed.id.uuidString.lowercased())
            } catch {
                store.mentorAssignedTasks.insert(removed, at: 0)
                checklistError = "Could not delete checklist item: \(error.localizedDescription)"
            }
        }
    }

    var body: some View {
        List {
            Section("Mentee Checklist") {
                    Button {
                        showChecklistSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checklist")
                                .foregroundStyle(Color.crimzon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Add Custom Checklist Item")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Send tailored docs, flight, or eSIM plan to mentee")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(store.mentorAssignedTasks) { task in
                        HStack(spacing: 10) {
                            Image(systemName: task.isDone ? "checkmark.circle.fill" : "clock.badge")
                                .foregroundStyle(task.isDone ? .green : Color.crimzon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.subheadline.weight(.semibold))
                                Text("\(task.updatedByMentor) · \(task.phase.rawValue)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(task.isDone ? "Done" : "Pending")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((task.isDone ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                                .foregroundStyle(task.isDone ? .green : .orange)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                deleteAssignedTask(task)
                            }
                        }
                    }
                }

                Section("Active Mentee Conversations") {
                    if store.mentorThreads.isEmpty {
                        Text("No active mentee conversations yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach($store.mentorThreads) { $thread in
                        NavigationLink(destination: ChatThreadView(thread: $thread)) {
                            HStack(spacing: 12) {
                                PeerAvatarView(name: thread.peer.name, avatarUrl: thread.peer.avatarUrl, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        HStack(spacing: 6) {
                                            Text(thread.peer.name).font(.headline)
                                            if thread.unread {
                                                Circle()
                                                    .fill(Color.crimzon)
                                                    .frame(width: 8, height: 8)
                                            }
                                        }
                                        Spacer()
                                        Text(thread.messages.last?.timestamp ?? "")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(thread.lastPreviewText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .listSectionSpacing(8)
            .refreshable {
                await store.loadFromSupabase()
            }
            .scrollContentBackground(.hidden)
            .modifier(ActiveThreadPush(threads: $store.mentorThreads))
            .sheet(isPresented: $showChecklistSheet) {
                NavigationStack {
                    Form {
                        Section("For Mentee") {
                            if menteeOptions.isEmpty {
                                Text("No mentees in active chats yet.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Picker("Mentee", selection: $checklistRecipient) {
                                    ForEach(menteeOptions, id: \.1) { name, uid in
                                        Text(name).tag(uid)
                                    }
                                }
                            }
                        }
                        Section("Phase") {
                            Picker("Phase", selection: $checklistPhase) {
                                ForEach(KitPhase.allCases, id: \.self) { phase in
                                    Text(phase.rawValue).tag(phase)
                                }
                            }
                        }
                        Section("Item Details") {
                            TextField("Title (e.g. Best eSIM Plan / Apostille Docs)", text: $checklistTitle)
                            TextField("Personalized recommendation & budget note...", text: $checklistNote, axis: .vertical)
                                .lineLimit(3...5)
                        }
                        if let checklistError {
                            Section {
                                Text(checklistError)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                        }
                        Section {
                            Button(isSendingChecklist ? "Sending..." : "Send to Mentee Checklist") {
                                let t = checklistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                let n = checklistNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !t.isEmpty, !isSendingChecklist else { return }
                                isSendingChecklist = true
                                checklistError = nil
                                Task {
                                    defer { isSendingChecklist = false }
                                    do {
                                        try await store.addMentorChecklistTask(
                                            phase: checklistPhase,
                                            title: t,
                                            subtitle: "Customized by your mentor",
                                            note: n.isEmpty ? "Tailored to your move & budget." : n,
                                            recipientEmail: checklistRecipient
                                        )
                                        checklistTitle = ""
                                        checklistNote = ""
                                        showChecklistSheet = false
                                    } catch {
                                        checklistError = "Could not send item: \(error.localizedDescription)"
                                    }
                                }
                            }
                            .foregroundStyle(Color.crimzon)
                            .disabled(isSendingChecklist || menteeOptions.isEmpty || checklistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .onAppear {
                        let validIds = Set(menteeOptions.map(\.1))
                        if !validIds.contains(checklistRecipient), let first = menteeOptions.first?.1 {
                            checklistRecipient = first
                        }
                        checklistError = nil
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("New Checklist Item")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Cancel") { showChecklistSheet = false }
                                .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium])
            }
    }
}

private struct MentorEarningsTab: View {
    @EnvironmentObject var store: BTDTStore
    @State private var showSessionsBreakdown = false
    @State private var settingsError: String? = nil
    @State private var isSavingSettings = false

    private func toggleService(_ keyPath: ReferenceWritableKeyPath<BTDTStore, Bool>) {
        guard !isSavingSettings else { return }
        let previous = store[keyPath: keyPath]
        let next = !previous
        settingsError = nil
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            store[keyPath: keyPath] = next
        }
        isSavingSettings = true
        Task {
            defer { isSavingSettings = false }
            do {
                try await store.syncMentorSettingsToSupabase()
            } catch {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    store[keyPath: keyPath] = previous
                }
                settingsError = error.localizedDescription
            }
        }
    }

    private var completedPayouts: [(String, String, String, String)] {
        store.mentorRequests
            .filter { $0.status == "completed" }
            .map { req in
                let price = req.priceEur > 0 ? "€\(req.priceEur).00" : "Free (Beta)"
                let details = req.slotLabel.isEmpty ? req.tier : "\(req.tier) · \(req.slotLabel)"
                return (req.studentName, details, "Completed", price)
            }
    }

    private var totalBalanceEur: Int {
        store.mentorRequests
            .filter { $0.status == "completed" }
            .reduce(0) { sum, req in
                sum + max(req.priceEur, 0)
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                    // Chic Minimal Payout Hero Card
                    Button {
                        showSessionsBreakdown = true
                    } label: {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("BOOKING LEDGER · FREE BETA")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(Color.crimzon)
                                Spacer()
                                Label("Completed Only", systemImage: "checkmark.seal.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }

                            HStack(alignment: .lastTextBaseline) {
                                Text("€\(totalBalanceEur).00")
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text("\(completedPayouts.count) completed")
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            }

                            Text("Payments and payouts are disabled during Free Beta. Sessions are free (€0) and only completed sessions appear here.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(18)
                        .background(
                            LinearGradient(
                                colors: [Color.crimzon.opacity(0.12), Color.crimzonDeep, Color.cardSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color.crimzon.opacity(0.28), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("BOOKABLE SERVICES")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text("Control which tiers students can book on your profile.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 4)

                    if let settingsError {
                        Text(settingsError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }

                    // Chic Minimal Service Cards
                    ServiceToggleCard(
                        icon: "bubble.left.and.text.bubble.right.fill",
                        title: "Async Q&A",
                        subtitle: "Voice & text replies within 24h",
                        price: "Free (Beta)",
                        isOn: store.acceptAsync,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptAsync) }
                    )

                    ServiceToggleCard(
                        icon: "video.fill",
                        title: "1-on-1 Video Call",
                        subtitle: "30-min live screen-share session",
                        price: "Free (Beta)",
                        isOn: store.acceptCalls,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptCalls) }
                    )

                    ServiceToggleCard(
                        icon: "airplane.arrival",
                        title: "Airport Concierge",
                        subtitle: "Meet at arrivals & transit setup",
                        price: "Free (Beta)",
                        isOn: store.acceptPickup,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptPickup) }
                    )
                }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .refreshable {
            await store.loadFromSupabase()
        }
        .sheet(isPresented: $showSessionsBreakdown) {
                NavigationStack {
                    List {
                        Section("Completed Sessions (\(completedPayouts.count) Total)") {
                            if completedPayouts.isEmpty {
                                Text("No completed sessions yet.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(Array(completedPayouts.enumerated()), id: \.offset) { _, item in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.0).font(.headline)
                                        Text("\(item.1) · \(item.2)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.3)
                                        .font(.subheadline.monospacedDigit().weight(.bold))
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("Verified Sessions")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showSessionsBreakdown = false }
                                .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium, .large])
            }
    }
}

private struct ServiceToggleCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let price: String
    let isOn: Bool
    var isDisabled: Bool = false
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isOn ? Color.crimzon.opacity(0.14) : Color.black.opacity(0.05))
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isOn ? Color.crimzon : .secondary)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(price)
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(isOn ? Color.crimzon : .secondary)
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.crimzon : .black.opacity(0.22))
            }
            .padding(14)
            .background(Color.cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isOn ? Color.crimzon.opacity(0.35) : Color.surfaceBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

private struct MentorProfileTab: View {
    @EnvironmentObject var store: BTDTStore
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var isEditingOrigin = false
    @State private var isEditingLanguages = false
    @State private var isEditingAbout = false
    @FocusState private var aboutFocused: Bool
    @State private var showAvailabilitySheet = false
    @State private var showAuraReviews = false
    @State private var mentorReviews: [RemoteMentorReview] = []
    @State private var isLoadingReviews = false
    @State private var reviewsError: String? = nil
    @State private var languageInput = ""

    private func loadMentorReviews() async {
        guard SupabaseConfig.isConfigured, let uid = SupabaseService.shared.currentUserId else { return }
        isLoadingReviews = true
        defer { isLoadingReviews = false }
        do {
            mentorReviews = try await SupabaseService.shared.fetchMentorReviews(mentorId: uid)
            reviewsError = nil
        } catch {
            reviewsError = "Could not load reviews: \(error.localizedDescription)"
        }
    }

    private func formatReviewDate(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = withFrac.date(from: iso) ?? plain.date(from: iso) else { return "" }
        let out = DateFormatter()
        out.dateStyle = .medium
        out.timeStyle = .none
        return out.string(from: date)
    }
    @State private var profileSaveError: String? = nil
    @State private var availabilityError: String? = nil
    @State private var isSavingAvailability = false
    @State private var isSyncingCalendar = false

    private func minutesSinceMidnight(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private let weekDays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    private func formatCampusTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        fmt.timeZone = TimeZone.current
        return fmt.string(from: date)
    }

    private var summaryHours: String {
        let ordered = weekDays.filter { store.availableDays.contains($0) }
        let dayLabel = ordered.isEmpty ? "No days" : (ordered.count == 5 && ordered == ["Mon", "Tue", "Wed", "Thu", "Fri"] ? "Mon–Fri" : ordered.joined(separator: ", "))
        let abbr = TimeZone.current.abbreviation() ?? ""
        return "\(dayLabel) · \(formatCampusTime(store.mentorStartTime))–\(formatCampusTime(store.mentorEndTime)) \(abbr)"
    }

    private let homeCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()
    private let allLanguages = ["English", "German", "Hindi", "Mandarin", "Spanish", "French", "Portuguese", "Turkish", "Italian", "Arabic", "Korean", "Japanese", "Polish", "Dutch", "Vietnamese"]

    private var languageSuggestions: [String] {
        let q = languageInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return allLanguages.filter {
            $0.localizedCaseInsensitiveContains(q) && !store.mentorLanguages.contains($0)
        }
    }

    private func addLanguage(_ lang: String) {
        let clean = lang.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.mentorLanguages.insert(clean.capitalized)
        languageInput = ""
    }

    var body: some View {
        Form {
            if let profileSaveError {
                    Section {
                        Text(profileSaveError)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }

                // Combined Profile Photo, Name & About Me Card
                let mentorLocalPhoto = store.mentorPhotoData
                let mentorRemoteAvatar = store.avatarUrl
                let mentorInitial = String((store.userName.isEmpty ? "M" : store.userName).prefix(1))
                Section {
                    HStack(spacing: 14) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                if let data = mentorLocalPhoto, let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipShape(Circle())
                                } else if let urlStr = mentorRemoteAvatar, let url = URL(string: urlStr) {
                                    AsyncImage(url: url) { phase in
                                        if let img = phase.image {
                                            img.resizable().scaledToFill()
                                        } else {
                                            Circle().fill(Color.crimzon.opacity(0.22))
                                        }
                                    }
                                    .frame(width: 64, height: 64)
                                    .clipShape(Circle())
                                } else {
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.22))
                                        .frame(width: 64, height: 64)
                                        .overlay(
                                            Text(mentorInitial)
                                                .font(.title2.bold())
                                                .foregroundStyle(Color.crimzon)
                                        )
                                }
                                Text("Edit")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .onChange(of: selectedPhotoItem) { _, newItem in
                            guard let newItem else { return }
                            Task {
                                defer { selectedPhotoItem = nil }
                                do {
                                    if let raw = try await newItem.loadTransferable(type: Data.self) {
                                        let compressed = SupabaseService.shared.normalizedJPEGData(from: raw, maxDimension: 600, quality: 0.78)
                                        if let uploadedUrl = try await SupabaseService.shared.uploadAvatar(imageData: compressed) {
                                            store.avatarUrl = uploadedUrl
                                        } else if SupabaseConfig.isConfigured {
                                            profileSaveError = "Could not upload profile photo. Please try again."
                                            return
                                        }
                                        store.saveMentorPhoto(compressed)
                                        profileSaveError = nil
                                    }
                                } catch {
                                    profileSaveError = "Photo upload failed: \(error.localizedDescription)"
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(store.userName.isEmpty ? "Mentor" : store.userName)
                                    .font(.headline)
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                let rawSlug = store.userName
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                    .lowercased()
                                    .replacingOccurrences(of: " ", with: "-")
                                    .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                                let slug = rawSlug.isEmpty ? "mentor" : rawSlug
                                if let shareURL = URL(string: "https://btdt.app/mentor/\(slug)") {
                                    ShareLink(item: shareURL) {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.crimzon)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            Button {
                                showAuraReviews = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.caption2)
                                    Text(store.mentorAura > 0 ? "Aura \(store.mentorAura)/100" : "New Mentor · Aura 0")
                                        .font(.caption.weight(.semibold))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .foregroundStyle(Color.crimzon)
                            }
                            .buttonStyle(.borderless)

                            HStack(spacing: 4) {
                                Image(systemName: store.calendarConnected ? "calendar.badge.checkmark" : "calendar")
                                    .font(.caption2)
                                    .foregroundStyle(store.calendarConnected ? .green : .secondary)
                                Text(summaryHours)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let lastSeen = store.lastSeenLabel {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(store.isMentorOnline ? Color.green : Color.red)
                                        .frame(width: 7, height: 7)
                                    Text(lastSeen)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(store.isMentorOnline ? .green : .red)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    if isEditingAbout {
                        TextField("About me", text: $store.mentorBio, axis: .vertical)
                            .font(.caption)
                            .lineLimit(2...5)
                            .focused($aboutFocused)
                    } else {
                        Text(store.mentorBio.isEmpty ? "Tap Edit to add a short bio for incoming students." : store.mentorBio)
                            .font(.caption)
                            .foregroundStyle(store.mentorBio.isEmpty ? Color.secondary : .primary)
                            .lineLimit(3)
                    }
                } header: {
                    HStack {
                        Text("Profile & About Me")
                        Spacer()
                        Button(isEditingAbout ? "Save" : "Edit") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isEditingAbout {
                                    profileSaveError = nil
                                    Task {
                                        do {
                                            try await store.syncMentorOnboardingToSupabase()
                                        } catch {
                                            profileSaveError = error.localizedDescription
                                        }
                                    }
                                }
                                isEditingAbout.toggle()
                                aboutFocused = isEditingAbout
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                        .textCase(nil)
                    }
                }

                // Origin, Campus & Course (Compact by default; expands on Edit, shrinks on Save)
                Section {
                    if isEditingOrigin {
                        Picker("Home Country", selection: $store.mentorHomeCountry) {
                            ForEach(homeCountries, id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Study Country", selection: $store.mentorHostCountry) {
                            ForEach(UniversityCatalog.countries, id: \.self) { Text($0).tag($0) }
                        }
                        .onChange(of: store.mentorHostCountry) { _, newCountry in
                            if let first = UniversityCatalog.universities(in: newCountry).first {
                                store.mentorUniversity = first.name
                            }
                        }
                        Picker("Host University", selection: $store.mentorUniversity) {
                            ForEach(UniversityCatalog.universities(in: store.mentorHostCountry)) { u in
                                Text(u.name).tag(u.name)
                            }
                        }
                        TextField("Course / Degree & Year", text: $store.mentorDegree)
                    } else {
                        HStack(spacing: 12) {
                            Image(UniversityCatalog.assetName(for: store.mentorUniversity))
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(store.mentorHomeCountry) → \(store.mentorUniversity)")
                                    .font(.subheadline.weight(.semibold))
                                Text(store.mentorDegree.isEmpty ? store.mentorHostCountry : "\(store.mentorHostCountry) · \(store.mentorDegree)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    HStack {
                        Text("Origin & Campus")
                        Spacer()
                        Button(isEditingOrigin ? "Save" : "Edit") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isEditingOrigin {
                                    profileSaveError = nil
                                    Task {
                                        do {
                                            try await store.syncMentorOnboardingToSupabase()
                                        } catch {
                                            profileSaveError = error.localizedDescription
                                        }
                                    }
                                }
                                isEditingOrigin.toggle()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                        .textCase(nil)
                    }
                }

                // Languages Known (Compact by default; expands on Edit, shrinks on Save)
                Section {
                    if isEditingLanguages {
                        HStack {
                            TextField("Type a language (e.g. Spanish)", text: $languageInput)
                                .autocorrectionDisabled()
                                .onSubmit { addLanguage(languageSuggestions.first ?? languageInput) }
                            Button("Add") {
                                addLanguage(languageSuggestions.first ?? languageInput)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(languageInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !languageSuggestions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(languageSuggestions, id: \.self) { suggestion in
                                        Button("+ \(suggestion)") {
                                            addLanguage(suggestion)
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.crimzon.opacity(0.22))
                                        .foregroundStyle(Color.crimzon)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(store.mentorLanguages).sorted(), id: \.self) { lang in
                                HStack(spacing: 4) {
                                    Text(lang)
                                        .font(.caption.weight(.semibold))
                                    if isEditingLanguages {
                                        Button {
                                            store.mentorLanguages.remove(lang)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                    }
                                }
                                .padding(.vertical, 5)
                                .padding(.horizontal, 10)
                                .background(Color.crimzon.opacity(isEditingLanguages ? 1.0 : 0.22))
                                .foregroundStyle(isEditingLanguages ? .white : Color.crimzon)
                                .clipShape(Capsule())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    HStack {
                        Text("Languages Known")
                        Spacer()
                        Button(isEditingLanguages ? "Save" : "Edit") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isEditingLanguages {
                                    if !languageInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        addLanguage(languageSuggestions.first ?? languageInput)
                                    }
                                    isEditingLanguages = false
                                    profileSaveError = nil
                                    Task {
                                        do {
                                            try await store.syncMentorOnboardingToSupabase()
                                        } catch {
                                            profileSaveError = error.localizedDescription
                                        }
                                    }
                                } else {
                                    isEditingLanguages = true
                                }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                        .textCase(nil)
                    }
                }
                // Availability & Calendar Sync (Full-page sheet, automatic background timezone conversion)
                Section {
                    Button {
                        showAvailabilitySheet = true
                    } label: {
                        HStack {
                            Image(systemName: store.calendarConnected ? "calendar.badge.checkmark" : "calendar")
                                .foregroundStyle(store.calendarConnected ? .green : Color.crimzon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(summaryHours)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                if let lastSeen = store.lastSeenLabel {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(store.isMentorOnline ? .green : .red)
                                            .frame(width: 7, height: 7)
                                        Text(lastSeen)
                                            .font(.caption2)
                                            .foregroundStyle(store.isMentorOnline ? .green : .red)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                } header: {
                    HStack {
                        Text("Availability & Calendar")
                        Spacer()
                        Button("Edit") { showAvailabilitySheet = true }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.crimzon)
                            .textCase(nil)
                    }
                }
            }
            .listSectionSpacing(8)
            .refreshable {
                await store.loadFromSupabase()
                await loadMentorReviews()
            }
            .scrollContentBackground(.hidden)
            .sheet(isPresented: $showAuraReviews) {
                NavigationStack {
                    List {
                        Section {
                            if isLoadingReviews && mentorReviews.isEmpty {
                                HStack {
                                    Spacer()
                                    ProgressView()
                                    Spacer()
                                }
                            } else if let reviewsError {
                                Text(reviewsError)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            } else if mentorReviews.isEmpty {
                                Text("No mentee reviews yet.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(mentorReviews) { review in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(review.reviewerName)
                                                .font(.subheadline.weight(.semibold))
                                            Spacer()
                                            Text("\(review.rating)/10")
                                                .font(.caption.bold())
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.crimzon.opacity(0.14), in: Capsule())
                                                .foregroundStyle(Color.crimzon)
                                        }
                                        if !review.trimmedComment.isEmpty {
                                            Text(review.trimmedComment)
                                                .font(.subheadline)
                                                .foregroundStyle(.primary)
                                        }
                                        let dateText = formatReviewDate(review.created_at)
                                        if !dateText.isEmpty {
                                            Text(dateText)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        } header: {
                            Text("Recent Mentee Reviews (Out of 10)")
                        } footer: {
                            Text("Aura uses a damped average across completed-session reviews so consistent ratings build higher scores.")
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("Aura · \(store.mentorAura)/100")
                    .navigationBarTitleDisplayMode(.inline)
                    .task {
                        await loadMentorReviews()
                    }
                    .refreshable {
                        await store.loadFromSupabase()
                        await loadMentorReviews()
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAuraReviews = false }
                                .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showAvailabilitySheet) {
                NavigationStack {
                    Form {
                        Section("Available Days") {
                            HStack(spacing: 6) {
                                ForEach(weekDays, id: \.self) { day in
                                    let active = store.availableDays.contains(day)
                                    Button {
                                        if active { store.availableDays.remove(day) }
                                        else { store.availableDays.insert(day) }
                                    } label: {
                                        Text(day)
                                            .font(.caption2.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(active ? Color.crimzon : Color.black.opacity(0.06))
                                            .foregroundStyle(active ? .white : .primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Section("Available Hours (Your Local Time · \(TimeZone.current.abbreviation() ?? "Local"))") {
                            DatePicker("From", selection: $store.mentorStartTime, displayedComponents: .hourAndMinute)
                            DatePicker("To", selection: $store.mentorEndTime, displayedComponents: .hourAndMinute)
                        }

                        Section {
                            Toggle("Show as Online", isOn: Binding(
                                get: { store.isMentorOnline },
                                set: { next in
                                    let prev = store.isMentorOnline
                                    let prevLastOnline = store.lastOnlineDate
                                    let offlineStamp: Date? = next ? nil : Date()
                                    store.isMentorOnline = next
                                    if let offlineStamp { store.lastOnlineDate = offlineStamp }
                                    Task {
                                        do {
                                            try await SupabaseService.shared.saveProfileDetails(
                                                isOnline: next,
                                                lastOnlineAt: offlineStamp.map { BTDTStore.iso8601String(from: $0) }
                                            )
                                        } catch {
                                            store.isMentorOnline = prev
                                            store.lastOnlineDate = prevLastOnline
                                            availabilityError = error.localizedDescription
                                        }
                                    }
                                }
                            ))
                            .tint(.green)
                            Toggle("Sync Apple Calendar", isOn: Binding(
                                get: { store.calendarConnected },
                                set: { next in
                                    guard !isSyncingCalendar else { return }
                                    availabilityError = nil
                                    isSyncingCalendar = true
                                    Task {
                                        defer { isSyncingCalendar = false }
                                        if next {
                                            do {
                                                let busy = try await CalendarSyncManager.requestAccessAndFetchBusyIntervals(daysAhead: 14)
                                                try await SupabaseService.shared.replaceMyBusySlots(busy)
                                                try await SupabaseService.shared.saveProfileDetails(calendarConnected: true)
                                                store.calendarConnected = true
                                            } catch {
                                                store.calendarConnected = false
                                                availabilityError = error.localizedDescription
                                            }
                                        } else {
                                            do {
                                                try await SupabaseService.shared.clearMyBusySlots()
                                                try await SupabaseService.shared.saveProfileDetails(calendarConnected: false)
                                                store.calendarConnected = false
                                            } catch {
                                                availabilityError = error.localizedDescription
                                            }
                                        }
                                    }
                                }
                            ))
                            .tint(.crimzon)
                            .disabled(isSyncingCalendar)
                        } header: {
                            Text("Status & Calendar")
                        } footer: {
                            Text("When enabled, BTDT hides your busy Apple Calendar times from student booking slots for the next 14 days. Event titles are never stored.")
                        }

                        if let availabilityError {
                            Section {
                                Text(availabilityError)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .onAppear { availabilityError = nil }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("Availability")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(isSavingAvailability ? "Saving..." : "Done") {
                                guard !isSavingAvailability else { return }
                                if minutesSinceMidnight(store.mentorEndTime) <= minutesSinceMidnight(store.mentorStartTime) {
                                    availabilityError = "End time must be later than start time."
                                    return
                                }
                                availabilityError = nil
                                isSavingAvailability = true
                                Task {
                                    defer { isSavingAvailability = false }
                                    do {
                                        if store.calendarConnected {
                                            let busy = try await CalendarSyncManager.requestAccessAndFetchBusyIntervals(daysAhead: 14)
                                            try await SupabaseService.shared.replaceMyBusySlots(busy)
                                        }
                                        try await store.syncMentorSettingsToSupabase()
                                        showAvailabilitySheet = false
                                    } catch {
                                        availabilityError = error.localizedDescription
                                    }
                                }
                            }
                            .foregroundStyle(Color.crimzon)
                            .disabled(isSavingAvailability)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.large])
                .preferredColorScheme(.light)
            }
    }
}
