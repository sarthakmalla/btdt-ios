import SwiftUI
import PhotosUI

struct MentorTopBar: ViewModifier {
    @EnvironmentObject var store: BTDTStore
    @State private var showNotifications = false
    var showSignOut = false

    private var unreadCount: Int {
        store.mentorRequests.filter { $0.status == "pending" }.count
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.isMentorOnline.toggle()
                            if !store.isMentorOnline { store.lastOnlineDate = Date() }
                        }
                        let online = store.isMentorOnline
                        Task { try? await SupabaseService.shared.saveProfileDetails(isOnline: online) }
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

                }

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
                            .foregroundStyle(unreadCount > 0 ? Color.crimzon : .white.opacity(0.85))
                        }

                        if showSignOut {
                            Button("Sign Out", role: .destructive) { store.signOut() }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .sheet(isPresented: $showNotifications) {
                NavigationStack {
                    List {
                        Section("Notifications") {
                            ForEach(store.mentorRequests) { req in
                                HStack(spacing: 10) {
                                    Image(systemName: req.status == "pending" ? "bell.badge.fill" : "checkmark.circle.fill")
                                        .foregroundStyle(req.status == "pending" ? Color.crimzon : .green)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(req.studentName) · \(req.tier)")
                                            .font(.subheadline.weight(.semibold))
                                        Text(req.topic)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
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
                    }
                }
                .presentationDetents([.medium])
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
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

                    Button(otpSent ? "Resend" : "Send OTP") {
                        Task {
                            do {
                                try await SupabaseService.shared.sendEduOTP(eduEmail: eduEmail.trimmingCharacters(in: .whitespaces))
                                otpSent = true
                                statusText = "OTP sent to \(eduEmail)"
                            } catch {
                                statusText = error.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.crimzon)
                    .disabled(eduEmail.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if otpSent {
                    HStack(spacing: 8) {
                        TextField("6-digit OTP", text: $otpCode)
                            .keyboardType(.numberPad)
                            .padding(10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

                        Button("Verify") {
                            Task {
                                do {
                                    let cleanEdu = eduEmail.trimmingCharacters(in: .whitespaces)
                                    try await SupabaseService.shared.verifyEduOTP(eduEmail: cleanEdu, code: otpCode.trimmingCharacters(in: .whitespaces))
                                    store.completeMentorVerification(eduEmail: cleanEdu)
                                    statusText = "Mentor .edu email verified!"
                                } catch {
                                    statusText = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(otpCode.trimmingCharacters(in: .whitespaces).count < 6)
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
                    .background(idUploaded ? Color.green.opacity(0.18) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(idUploaded ? .green : .white)
                }
                .onChange(of: selectedIDItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        do {
                            if let data = try await newItem.loadTransferable(type: Data.self) {
                                _ = try await SupabaseService.shared.uploadStudentID(imageData: data)
                                idUploaded = true
                                statusText = "Student ID uploaded for admin review!"
                            }
                        } catch {
                            statusText = error.localizedDescription
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color.cardSurface.opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.1), lineWidth: 0.8))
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
        ZStack(alignment: .bottom) {
            Group {
                switch store.mentorTab {
                case 0: MentorMenteesTab()
                case 1: MentorRequestsTab()
                case 2: MentorEarningsTab()
                default: MentorProfileTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentMargins(.bottom, store.isInChatThread ? 0 : 88, for: .scrollContent)

            // Altiq Editorial Floating Glass Pill Dock (hidden inside active chat thread)
            if !store.isInChatThread {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.id) { tab in
                        let active = store.mentorTab == tab.id
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.mentorTab = tab.id
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 16, weight: active ? .semibold : .regular))
                                Text(tab.title)
                                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(active ? Color.crimzon : Color.white.opacity(0.58))
                            .background(
                                Capsule()
                                    .fill(active ? Color.crimzon.opacity(0.16) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .modifier(LiquidGlassCapsuleModifier())
                .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
                .padding(.horizontal, 20)
                .padding(.bottom, 2)
                .ignoresSafeArea(.keyboard)
            }
        }
        .tint(.crimzon)
    }
}

private struct MentorRequestsTab: View {
    @EnvironmentObject var store: BTDTStore
    @State private var filter = "All"
    private let filters = ["All", "Pending", "Accepted"]

    private var visibleRequests: [Binding<MentorRequest>] {
        $store.mentorRequests.filter { req in
            switch filter {
            case "Pending": return req.wrappedValue.status == "pending"
            case "Accepted": return req.wrappedValue.status == "accepted"
            default: return true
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
                            .background(active ? Color.crimzon : Color.white.opacity(0.06))
                            .foregroundStyle(active ? .white : .white.opacity(0.72))
                            .clipShape(Capsule())
                        }
                        Spacer()
                    }
                    .padding(.top, 4)

                    if visibleRequests.isEmpty {
                        Text("No booking requests yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(24)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    ForEach(visibleRequests) { $req in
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
                                        .foregroundStyle(.white)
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
                                    .background(Color.white.opacity(0.07))
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }

                            // Ticket-stub dashed divider
                            Rectangle()
                                .fill(Color.clear)
                                .frame(height: 1)
                                .overlay(
                                    Rectangle()
                                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                        .foregroundStyle(Color.white.opacity(0.12))
                                )

                            // Topic + Requested Slot
                            VStack(alignment: .leading, spacing: 6) {
                                Text("“\(req.topic)”")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.88))
                                Label(req.status.capitalized, systemImage: "clock")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            // Editorial Action Row
                            if req.status == "pending" {
                                HStack {
                                    Button {
                                        withAnimation(.spring(response: 0.25)) { req.status = "declined" }
                                        if let rid = req.remoteId {
                                            Task { try? await SupabaseService.shared.updateBookingStatus(id: rid, status: "cancelled") }
                                        }
                                    } label: {
                                        Text("Decline")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.white.opacity(0.55))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()

                                    Button {
                                        withAnimation(.spring(response: 0.25)) { req.status = "accepted" }
                                        if let rid = req.remoteId {
                                            let sId = req.studentId
                                            Task {
                                                try? await SupabaseService.shared.updateBookingStatus(id: rid, status: "confirmed")
                                                if let sId, let mId = SupabaseService.shared.currentUserId {
                                                    _ = try? await SupabaseService.shared.createOrGetThread(studentId: sId, mentorId: mId)
                                                    await store.loadFromSupabase()
                                                }
                                            }
                                        }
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
                                }
                            } else {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(req.status == "accepted" ? Color.green : Color.secondary)
                                        .frame(width: 7, height: 7)
                                    Text(req.status == "accepted" ? "Accepted · Ready in Chat" : "Declined")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(req.status == "accepted" ? .green : .secondary)
                                }
                            }
                        }
                        .padding(16)
                        .background(
                            LinearGradient(
                                colors: [Color.cardSurface.opacity(0.95), Color.obsidian.opacity(0.92)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color.white.opacity(0.1), lineWidth: 0.75)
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

    private var menteeOptions: [(String, String)] {
        store.mentorThreads.map { ($0.peer.name, $0.peer.remoteId ?? $0.peer.name) }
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
                                    .foregroundStyle(.white)
                                Text("Send tailored docs, flight, or eSIM plan to mentee")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
                                Circle()
                                    .fill(Color.crimzon.opacity(0.2))
                                    .frame(width: 40, height: 40)
                                    .overlay(Text(String(thread.peer.name.prefix(1))).bold().foregroundStyle(Color.crimzon))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(thread.peer.name).font(.headline)
                                        Spacer()
                                        Text(thread.messages.last?.timestamp ?? "Now")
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
                        Section {
                            Button("Send to Mentee Checklist") {
                                let t = checklistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                let n = checklistNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !t.isEmpty else { return }
                                store.addMentorChecklistTask(
                                    phase: checklistPhase,
                                    title: t,
                                    subtitle: "Customized by your mentor",
                                    note: n.isEmpty ? "Tailored to your move & budget." : n,
                                    recipientEmail: checklistRecipient
                                )
                                checklistTitle = ""
                                checklistNote = ""
                                showChecklistSheet = false
                            }
                            .foregroundStyle(Color.crimzon)
                            .disabled(menteeOptions.isEmpty || checklistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .onAppear {
                        if checklistRecipient.isEmpty, let first = menteeOptions.first?.1 {
                            checklistRecipient = first
                        }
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

    private var completedPayouts: [(String, String, String, String)] {
        store.mentorRequests
            .filter { $0.status == "accepted" }
            .map { req in
                let price = req.tier.contains("80") ? "€80.00" : (req.tier.contains("15") ? "€15.00" : "€25.00")
                return (req.studentName, req.tier, "Confirmed", price)
            }
    }

    private var totalBalanceEur: Int {
        store.mentorRequests
            .filter { $0.status == "accepted" }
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
                                Text("PAYOUT BALANCE")
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(Color.crimzon)
                                Spacer()
                                Label("Stripe Instant", systemImage: "checkmark.seal.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }

                            HStack(alignment: .lastTextBaseline) {
                                Text("€\(totalBalanceEur).00")
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text("\(completedPayouts.count) sessions")
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.72))
                            }
                        }
                        .padding(18)
                        .background(
                            LinearGradient(
                                colors: [Color.crimzon.opacity(0.22), Color.crimzonDeep.opacity(0.45), Color.cardSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color.crimzon.opacity(0.3), lineWidth: 1)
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

                    // Chic Minimal Service Cards
                    ServiceToggleCard(
                        icon: "bubble.left.and.text.bubble.right.fill",
                        title: "Async Q&A",
                        subtitle: "Voice & text replies within 24h",
                        price: "€15",
                        isOn: $store.acceptAsync
                    )

                    ServiceToggleCard(
                        icon: "video.fill",
                        title: "1-on-1 Video Call",
                        subtitle: "30-min live screen-share session",
                        price: "€25",
                        isOn: $store.acceptCalls
                    )

                    ServiceToggleCard(
                        icon: "airplane.arrival",
                        title: "Airport Pickup Add-On",
                        subtitle: "Meet at arrivals & transit setup",
                        price: "+€40",
                        isOn: $store.acceptPickup
                    )
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 24)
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
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}

private struct UniversityCrestView: View {
    let code: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
            VStack(spacing: 2) {
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.crimzon)
                Text(code)
                    .font(.system(size: code.count > 4 ? 9 : 11, weight: .bold, design: .monospaced))
                    .tracking(0.4)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 46, height: 46)
    }
}

private struct ServiceToggleCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let price: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isOn ? Color.crimzon.opacity(0.2) : Color.white.opacity(0.06))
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
                            .foregroundStyle(.white)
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
                    .foregroundStyle(isOn ? Color.crimzon : .white.opacity(0.25))
            }
            .padding(14)
            .background(Color.cardSurface.opacity(0.9))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isOn ? Color.crimzon.opacity(0.35) : Color.white.opacity(0.07), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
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

    private let auraReviews: [(String, String, Int, String)] = []

    private func universityAsset(for uni: String) -> String {
        switch uni {
        case "TU Munich": return "uni_tum"
        case "ETH Zürich": return "uni_ethz"
        case "University of Oxford": return "uni_oxford"
        case "University of Toronto": return "uni_uoft"
        case "McGill University": return "uni_mcgill"
        case "University of Bologna": return "uni_unibo"
        case "RWTH Aachen": return "uni_rwth"
        case "TU Delft": return "uni_delft"
        case "Trinity College Dublin": return "uni_tcd"
        default: return "uni_tum"
        }
    }

    private let homeCountries = ["India", "Nigeria", "Turkey", "Brazil", "Vietnam", "Colombia", "South Korea", "Sri Lanka", "Pakistan", "Bangladesh", "Nepal", "Indonesia", "Mexico", "Kenya"]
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
                // Combined Profile Photo, Name & About Me Card
                Section {
                    HStack(spacing: 14) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                if let data = store.mentorPhotoData, let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipShape(Circle())
                                } else {
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.22))
                                        .frame(width: 64, height: 64)
                                        .overlay(
                                            Text(String((store.userName.isEmpty ? "M" : store.userName).prefix(1)))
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
                            Task {
                                if let data = try? await newItem?.loadTransferable(type: Data.self) {
                                    await MainActor.run {
                                        store.saveMentorPhoto(data)
                                    }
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
                                let slug = store.userName
                                    .lowercased()
                                    .replacingOccurrences(of: " ", with: "-")
                                    .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "mentor"
                                let shareURL = URL(string: "https://btdt.app/mentor/\(slug)") ?? URL(string: "https://btdt.app")!
                                ShareLink(item: shareURL) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.crimzon)
                                }
                                .buttonStyle(.borderless)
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
                        Text(store.mentorBio)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(3)
                    }
                } header: {
                    HStack {
                        Text("Profile & About Me")
                        Spacer()
                        Button(isEditingAbout ? "Save" : "Edit") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isEditingAbout { store.syncMentorOnboardingToSupabase() }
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
                                Text("\(store.mentorHostCountry) · \(store.mentorDegree)")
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
                                if isEditingOrigin { store.syncMentorOnboardingToSupabase() }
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
                                    store.syncMentorOnboardingToSupabase()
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
                            if auraReviews.isEmpty {
                                Text("No mentee reviews yet.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(Array(auraReviews.enumerated()), id: \.offset) { _, rev in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(rev.0).font(.headline)
                                        Spacer()
                                        Text("\(rev.2)/10")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.crimzon.opacity(0.2))
                                            .foregroundStyle(Color.crimzon)
                                            .clipShape(Capsule())
                                    }
                                    Text(rev.1)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text("“\(rev.3)”")
                                        .font(.subheadline)
                                }
                                .padding(.vertical, 4)
                            }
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
                                            .background(active ? Color.crimzon : Color.white.opacity(0.08))
                                            .foregroundStyle(.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Section("Available Hours (Your Local Time · CET)") {
                            DatePicker("From", selection: $store.mentorStartTime, displayedComponents: .hourAndMinute)
                            DatePicker("To", selection: $store.mentorEndTime, displayedComponents: .hourAndMinute)
                        }

                        Section("Status & Calendar") {
                            Toggle("Show as Online", isOn: $store.isMentorOnline)
                                .tint(.green)
                                .onChange(of: store.isMentorOnline) { _, isOnline in
                                    if !isOnline { store.lastOnlineDate = Date() }
                                    Task { try? await SupabaseService.shared.saveProfileDetails(isOnline: isOnline) }
                                }
                            Toggle("Sync Apple Calendar", isOn: $store.calendarConnected)
                                .tint(.crimzon)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle("Availability")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAvailabilitySheet = false }
                                .foregroundStyle(Color.crimzon)
                        }
                    }
                }
                .presentationDetents([.large])
            }
        }
    }
}
