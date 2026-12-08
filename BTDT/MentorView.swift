import SwiftUI
import PhotosUI

struct MentorTopBar: ViewModifier {
    @EnvironmentObject var store: BTDTStore
    @State private var showNotifications = false
    @State private var isUpdatingStatus = false
    @State private var statusToggleError: String? = nil
    var showSignOut = false

    private var unreadCount: Int {
        store.mentorRequests.filter { $0.status == "pending" }.count
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        guard !isUpdatingStatus else { return }
                        let previous = store.isMentorOnline
                        let next = !previous
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.isMentorOnline = next
                            if !next { store.lastOnlineDate = Date() }
                        }
                        isUpdatingStatus = true
                        Task {
                            defer { isUpdatingStatus = false }
                            do {
                                try await SupabaseService.shared.saveProfileDetails(isOnline: next)
                            } catch {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    store.isMentorOnline = previous
                                }
                                statusToggleError = "Could not update online status: \(error.localizedDescription)"
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(store.isMentorOnline ? Color.green : Color.red)
                                .frame(width: 8, height: 8)
                            Text(store.isMentorOnline ? "Online" : "Offline")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(store.isMentorOnline ? .green : .red)
                        }
                    }
                    .disabled(isUpdatingStatus)

                }
                .hideGlassBackground()

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            showNotifications = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "bell.fill")
                                    .font(.caption.weight(.semibold))
                                if unreadCount > 0 {
                                    Text("\(unreadCount)")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                }
                            }
                            .foregroundStyle(unreadCount > 0 ? Color.crimzon : .primary)
                        }

                        if showSignOut {
                            Button("Sign Out", role: .destructive) { store.signOut() }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                    }
                }
                .hideGlassBackground()
            }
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
                                            Text(req.topic)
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
    @State private var otpCode = ""
    @State private var otpSent = false
    @State private var idUploaded = false
    @State private var selectedIDItem: PhotosPickerItem?
    @State private var statusText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(store.mentorVerified ? "Verified Mentor" : "Get Verified", systemImage: store.mentorVerified ? "checkmark.seal.fill" : "shield.checkerboard")
                    .font(.headline)
                    .foregroundStyle(store.mentorVerified ? .green : Color.crimzon)
                Spacer()
                if store.mentorVerified {
                    Text("ACTIVE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            if !store.mentorVerified {
                Text("Verify your .edu email via OTP to unlock your Verified Mentor badge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("yourname@university.edu", text: $eduEmail)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .padding(10)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

                    Button(otpSent ? "Resend" : "Verify .edu") {
                        let cleanEdu = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard MentorVerifyView.isAcademicEmail(cleanEdu) else {
                            statusText = "Enter a valid university email (.edu, .de, .ac, etc.)."
                            return
                        }
                        Task {
                            do {
                                try await SupabaseService.shared.sendEduOTP(eduEmail: cleanEdu)
                                otpSent = true
                                statusText = "OTP sent to \(cleanEdu)"
                            } catch let err as NSError {
                                if err.code == 202 {
                                    store.mentorEduEmail = cleanEdu
                                }
                                statusText = err.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.crimzon)
                    .disabled(eduEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if otpSent {
                    HStack(spacing: 8) {
                        TextField("6-digit OTP", text: $otpCode)
                            .keyboardType(.numberPad)
                            .padding(10)
                            .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

                        Button("Verify") {
                            Task {
                                do {
                                    let cleanEdu = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let cleanCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
                                    try await SupabaseService.shared.verifyEduOTP(eduEmail: cleanEdu, code: cleanCode)
                                    store.mentorEduEmail = cleanEdu
                                    statusText = "OTP confirmed and submitted for Admin approval."
                                } catch {
                                    statusText = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(otpCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 6)
                    }
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                PhotosPicker(selection: $selectedIDItem, matching: .images) {
                    HStack {
                        Image(systemName: idUploaded ? "checkmark.circle.fill" : "doc.badge.plus")
                        Text(idUploaded ? "Student ID Uploaded for Review" : "Upload Student ID Card")
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(idUploaded ? Color.green.opacity(0.14) : Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(idUploaded ? .green : .primary)
                }
                .onChange(of: selectedIDItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        defer { selectedIDItem = nil }
                        do {
                            if let data = try await newItem.loadTransferable(type: Data.self) {
                                if SupabaseConfig.isConfigured {
                                    if try await SupabaseService.shared.uploadStudentID(imageData: data) != nil {
                                        idUploaded = true
                                        statusText = "Student ID uploaded for admin review!"
                                    } else {
                                        statusText = "Could not upload Student ID. Please try again."
                                    }
                                } else {
                                    idUploaded = true
                                    statusText = "Student ID staged for review!"
                                }
                            }
                        } catch {
                            statusText = error.localizedDescription
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.surfaceBorder, lineWidth: 0.8))
    }
}

struct MentorView: View {
    @EnvironmentObject var store: BTDTStore

    private let tabs: [(id: Int, title: String, icon: String)] = [
        (0, "Chat", "bubble.left.and.bubble.right.fill"),
        (1, "Requests", "tray.full.fill"),
        (2, "Earnings", "eurosign.circle.fill"),
        (3, "Profile", "person.crop.circle.fill")
    ]

    var body: some View {
        Group {
            switch store.mentorTab {
            case 0: MentorMenteesTab()
            case 1: MentorRequestsTab()
            case 2: MentorEarningsTab()
            default: MentorProfileTab()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.isInChatThread {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.id) { tab in
                        let active = store.mentorTab == tab.id
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.isInChatThread = false
                                store.mentorTab = tab.id
                            }
                        } label: {
                            VStack(spacing: 3) {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 16, weight: active ? .semibold : .regular))
                                    if tab.id == 0 && store.mentorThreads.contains(where: \.unread) {
                                        Circle()
                                            .fill(Color.crimzon)
                                            .frame(width: 7, height: 7)
                                            .offset(x: 4, y: -2)
                                    }
                                }
                                Text(tab.title)
                                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(active ? Color.crimzon : Color.secondary)
                            .background(
                                Capsule()
                                    .fill(active ? Color.crimzon.opacity(0.14) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .modifier(LiquidGlassCapsuleModifier())
                .padding(.horizontal, 20)
                .padding(.bottom, 2)
                .background(Color.clear)
            }
        }
        .ignoresSafeArea(.keyboard)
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
        NavigationStack {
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
                                        store.mentorTab = 0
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
                                    Text(req.status == "completed" ? "Completed · Added to Earnings" : req.status.capitalized)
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
            .background(AltiqBackground())
            .refreshable {
                await store.loadFromSupabase()
            }
            .navigationTitle("Requests")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MentorTopBar())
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
        NavigationStack {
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
            .background(AltiqBackground())
            .navigationTitle("Chat")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MentorTopBar())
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
            .filter { $0.status == "accepted" || $0.status == "completed" }
            .map { req in
                let price = req.tier.contains("80") ? "€80.00" : (req.tier.contains("15") ? "€15.00" : "€25.00")
                let statusLabel = req.status == "completed" ? "Completed" : "Confirmed"
                return (req.studentName, req.tier, statusLabel, price)
            }
    }

    private var totalBalanceEur: Int {
        store.mentorRequests
            .filter { $0.status == "accepted" || $0.status == "completed" }
            .reduce(0) { sum, req in
                sum + (req.tier.contains("80") ? 80 : (req.tier.contains("15") ? 15 : 25))
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Chic Minimal Payout Hero Card
                    Button {
                        showSessionsBreakdown = true
                    } label: {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("BOOKING LEDGER")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(Color.crimzon)
                                Spacer()
                                Label("Tracked Sessions", systemImage: "checkmark.seal.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }

                            HStack(alignment: .lastTextBaseline) {
                                Text("€\(totalBalanceEur).00")
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text("\(completedPayouts.count) sessions")
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            }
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
                        price: "€15",
                        isOn: store.acceptAsync,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptAsync) }
                    )

                    ServiceToggleCard(
                        icon: "video.fill",
                        title: "1-on-1 Video Call",
                        subtitle: "30-min live screen-share session",
                        price: "€25",
                        isOn: store.acceptCalls,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptCalls) }
                    )

                    ServiceToggleCard(
                        icon: "airplane.arrival",
                        title: "Airport Concierge",
                        subtitle: "Meet at arrivals & transit setup",
                        price: "€80",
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
            .background(AltiqBackground())
            .navigationTitle("Earnings")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MentorTopBar())
            .sheet(isPresented: $showSessionsBreakdown) {
                NavigationStack {
                    List {
                        Section("Confirmed Sessions (\(completedPayouts.count) Total)") {
                            if completedPayouts.isEmpty {
                                Text("No confirmed sessions yet.")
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
    @State private var languageInput = ""
    @State private var profileSaveError: String? = nil
    @State private var availabilityError: String? = nil
    @State private var isSavingAvailability = false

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
        NavigationStack {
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
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(store.isMentorOnline ? Color.green : Color.red)
                                    .frame(width: 7, height: 7)
                                Text(store.lastSeenLabel)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(store.isMentorOnline ? .green : .red)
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
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(store.isMentorOnline ? .green : .red)
                                        .frame(width: 7, height: 7)
                                    Text(store.lastSeenLabel)
                                        .font(.caption2)
                                        .foregroundStyle(store.isMentorOnline ? .green : .red)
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
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Mentor Profile")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MentorTopBar(showSignOut: true))
            .sheet(isPresented: $showAuraReviews) {
                NavigationStack {
                    List {
                        Section("Recent Mentee Reviews (Out of 10)") {
                            Text("No mentee reviews yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("Aura · \(store.mentorAura)/100")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAuraReviews = false }
                                .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium])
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

                        Section("Status & Calendar") {
                            Toggle("Show as Online", isOn: Binding(
                                get: { store.isMentorOnline },
                                set: { next in
                                    let prev = store.isMentorOnline
                                    store.isMentorOnline = next
                                    if !next { store.lastOnlineDate = Date() }
                                    Task {
                                        do {
                                            try await SupabaseService.shared.saveProfileDetails(isOnline: next)
                                        } catch {
                                            store.isMentorOnline = prev
                                            availabilityError = error.localizedDescription
                                        }
                                    }
                                }
                            ))
                            .tint(.green)
                            Toggle("Sync Apple Calendar", isOn: $store.calendarConnected)
                                .tint(.crimzon)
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
}
