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
                store.mentorTab = 0
            } label: {
                HStack(spacing: 8) {
                    BTDTLogoMark(size: 20)
                    Text("BTDT")
                        .font(.title3.bold())
                        .foregroundStyle(.primary)
                    Text(String(localized: "role_gate.mentor_badge", defaultValue: "MENTOR"))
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
                        statusToggleError = String(localized: "mentor.error.status_update", defaultValue: "Could not update online status: \(error.localizedDescription)")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(store.isMentorOnline ? Color.green : Color.red)
                        .frame(width: 7, height: 7)
                    Text(store.isMentorOnline ? String(localized: "mentor.status.online", defaultValue: "Online") : String(localized: "mentor.status.offline", defaultValue: "Offline"))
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
                Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) { store.signOut() }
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
                    Section(String(localized: "mentor.notifications.title", defaultValue: "Notifications")) {
                        if store.mentorRequests.isEmpty {
                            Text(String(localized: "mentor.notifications.empty", defaultValue: "No notifications yet."))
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
                .navigationTitle(String(localized: "mentor.notifications.title", defaultValue: "Notifications"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "common.done", defaultValue: "Done")) { showNotifications = false }
                            .foregroundStyle(Color.crimzon)
                    }
                    .hideGlassBackground()
                }
            }
            .presentationDetents([.medium])
            .preferredColorScheme(.light)
        }
        .alert(String(localized: "mentor.alert.status_failed", defaultValue: "Status Update Failed"), isPresented: Binding(get: { statusToggleError != nil }, set: { if !$0 { statusToggleError = nil } })) {
            Button(String(localized: "common.ok", defaultValue: "OK"), role: .cancel) { statusToggleError = nil }
        } message: {
            Text(statusToggleError ?? "")
        }
    }
}

struct AcademicVerificationCard: View {
    enum Context {
        case profile
        case mentor
    }

    let context: Context
    @EnvironmentObject var store: BTDTStore
    @State private var eduEmail = ""
    @State private var otpCode = ""
    @State private var otpSentToEmail: String?
    @State private var isSendingOTP = false
    @State private var isVerifyingOTP = false
    @State private var isUploadingID = false
    @State private var idUploaded = false
    @State private var selectedIDItem: PhotosPickerItem?
    @State private var statusText: String?
    @State private var statusIsError = false

    private var isVerified: Bool {
        store.mentorVerified
    }

    private var headerTitle: String {
        if isVerified {
            return context == .mentor
                ? String(localized: "mentor.verify_card.verified", defaultValue: "Verified Mentor")
                : String(localized: "profile.verify_card.verified", defaultValue: "Verified Student")
        }
        if idUploaded {
            return String(localized: "mentor.verify_card.under_review", defaultValue: "Student ID Under Admin Review")
        }
        return context == .mentor
            ? String(localized: "mentor.verify_card.verify_prompt_unified", defaultValue: "Verify Academic Status")
            : String(localized: "profile.verify_card.verify_prompt", defaultValue: "Academic Verification")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    headerTitle,
                    systemImage: isVerified ? "checkmark.seal.fill" : (idUploaded ? "clock.badge.checkmark" : "shield.checkerboard")
                )
                .font(.headline)
                .foregroundStyle(isVerified ? .green : Color.crimzon)
                Spacer()
                if isVerified {
                    Text(String(localized: "mentor.verify_card.verified_badge", defaultValue: "VERIFIED"))
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundStyle(.green)
                } else if idUploaded {
                    Text(String(localized: "mentor.verify_card.in_review_badge", defaultValue: "IN REVIEW"))
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }

            if isVerified {
                if !store.mentorEduEmail.isEmpty {
                    Label(store.mentorEduEmail, systemImage: "envelope.badge.shield.half.filled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if idUploaded {
                    Label(
                        String(localized: "profile.verify_card.id_approved", defaultValue: "Verified via Student ID"),
                        systemImage: "person.text.rectangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } else {
                Text(
                    String(
                        localized: "profile.verify_card.instructions",
                        defaultValue: "Verify instantly with a 6-digit code sent to your university email, or upload your Student ID card for manual Admin review."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                // Option A: EDU / University Email OTP
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "profile.verify_card.option_a", defaultValue: "OPTION A · UNIVERSITY EMAIL OTP"))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField(
                            String(localized: "profile.verify_card.uni_email_placeholder", defaultValue: "name@university.edu"),
                            text: $eduEmail
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .padding(10)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

                        Button(
                            isSendingOTP
                                ? String(localized: "common.sending", defaultValue: "Sending...")
                                : (otpSentToEmail != nil
                                   ? String(localized: "profile.verify_card.resend_code", defaultValue: "Resend")
                                   : String(localized: "profile.verify_card.send_code", defaultValue: "Send Code"))
                        ) {
                            sendOTP()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.crimzon)
                        .font(.caption.weight(.semibold))
                        .disabled(isSendingOTP || eduEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let targetEmail = otpSentToEmail {
                        HStack(spacing: 8) {
                            TextField(
                                String(localized: "profile.verify_card.otp_placeholder", defaultValue: "6-digit code"),
                                text: $otpCode
                            )
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .padding(10)
                            .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                            .onChange(of: otpCode) { _, newValue in
                                let digits = newValue.filter(\.isNumber)
                                if digits != newValue || digits.count > 6 {
                                    otpCode = String(digits.prefix(6))
                                }
                            }

                            Button(
                                isVerifyingOTP
                                    ? String(localized: "common.verifying", defaultValue: "Verifying...")
                                    : String(localized: "profile.verify_card.verify_code", defaultValue: "Verify")
                            ) {
                                verifyOTP(for: targetEmail)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .font(.caption.weight(.semibold))
                            .disabled(isVerifyingOTP || otpCode.count != 6)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Rectangle().fill(Color.surfaceBorder).frame(height: 0.8)
                    Text(String(localized: "common.or_upper", defaultValue: "OR"))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                    Rectangle().fill(Color.surfaceBorder).frame(height: 0.8)
                }
                .padding(.vertical, 2)

                // Option B: Student ID Upload
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "profile.verify_card.option_b", defaultValue: "OPTION B · STUDENT ID UPLOAD"))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)

                    PhotosPicker(selection: $selectedIDItem, matching: .images) {
                        HStack {
                            if isUploadingID {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: idUploaded ? "checkmark.circle.fill" : "doc.badge.plus")
                            }
                            Text(
                                isUploadingID
                                    ? String(localized: "profile.verify_card.uploading_id", defaultValue: "Uploading Student ID...")
                                    : (idUploaded
                                       ? String(localized: "mentor.verify_card.id_uploaded_pending", defaultValue: "Student ID Uploaded — Pending Admin Review")
                                       : String(localized: "mentor.verify_card.upload_cta", defaultValue: "Upload Student ID Card for Admin Review"))
                            )
                        }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(idUploaded ? Color.green.opacity(0.14) : Color.crimzon.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(idUploaded ? .green : Color.crimzon)
                    }
                    .disabled(isUploadingID)
                    .onChange(of: selectedIDItem) { _, newItem in
                        guard let newItem else { return }
                        isUploadingID = true
                        Task {
                            defer {
                                selectedIDItem = nil
                                isUploadingID = false
                            }
                            do {
                                if let data = try await newItem.loadTransferable(type: Data.self) {
                                    if SupabaseConfig.isConfigured {
                                        if let uploadedUrl = try await SupabaseService.shared.uploadStudentID(imageData: data) {
                                            store.studentIdUrl = uploadedUrl
                                            idUploaded = true
                                            statusIsError = false
                                            statusText = String(localized: "mentor.verify_card.status_uploaded", defaultValue: "Student ID uploaded for manual Admin review.")
                                        } else {
                                            statusIsError = true
                                            statusText = String(localized: "mentor_verify.error.id_upload_failed", defaultValue: "Could not upload Student ID. Please try again.")
                                        }
                                    } else {
                                        idUploaded = true
                                        statusIsError = false
                                        statusText = String(localized: "mentor.verify_card.status_staged", defaultValue: "Student ID staged for manual Admin review.")
                                    }
                                }
                            } catch {
                                statusIsError = true
                                statusText = error.localizedDescription
                            }
                        }
                    }
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption2.weight(statusIsError ? .semibold : .regular))
                        .foregroundStyle(statusIsError ? .red : .secondary)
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
        .onChange(of: store.mentorEduEmail) { _, newEdu in
            if eduEmail.isEmpty, !newEdu.isEmpty {
                eduEmail = newEdu
            }
        }
    }

    private func sendOTP() {
        let cleanEdu = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard MentorVerifyView.isAcademicEmail(cleanEdu) else {
            statusIsError = true
            statusText = String(
                localized: "mentor.verify_card.unrecognized_domain",
                defaultValue: "Unrecognized academic domain — upload your Student ID below for manual Admin review."
            )
            return
        }
        guard !isSendingOTP else { return }
        isSendingOTP = true
        statusText = nil
        statusIsError = false
        Task {
            defer { isSendingOTP = false }
            do {
                try await SupabaseService.shared.sendEduOTP(email: cleanEdu)
                otpSentToEmail = cleanEdu
                otpCode = ""
                statusIsError = false
                statusText = String(
                    localized: "profile.verify_card.otp_sent",
                    defaultValue: "6-digit code sent to \(cleanEdu). Check your university inbox."
                )
            } catch {
                statusIsError = true
                statusText = error.localizedDescription
            }
        }
    }

    private func verifyOTP(for targetEmail: String) {
        let cleanCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode.count == 6, !isVerifyingOTP else { return }
        isVerifyingOTP = true
        statusText = nil
        statusIsError = false
        Task {
            defer { isVerifyingOTP = false }
            do {
                try await SupabaseService.shared.verifyEduOTP(email: targetEmail, code: cleanCode)
                let refreshedProfile = try await SupabaseService.shared.fetchMyProfile()
                if let me = refreshedProfile {
                    store.applyRemoteProfile(me)
                }
                if refreshedProfile?.edu_verified == true {
                    otpSentToEmail = nil
                    otpCode = ""
                    statusIsError = false
                    statusText = String(
                        localized: "profile.verify_card.otp_verified",
                        defaultValue: "University email verified!"
                    )
                } else {
                    statusIsError = true
                    statusText = String(
                        localized: "profile.verify_card.otp_not_confirmed",
                        defaultValue: "Verification could not be confirmed by the server. Please refresh and try again."
                    )
                }
                await store.loadFromSupabase()
            } catch {
                statusIsError = true
                statusText = error.localizedDescription
            }
        }
    }
}

struct MentorVerificationCard: View {
    var body: some View {
        AcademicVerificationCard(context: .mentor)
    }
}

struct MentorView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var loadedTabs: Set<Int> = [0]

    private var isMentorApproved: Bool {
        store.userRole == "mentor" && store.accountStatus == "approved"
    }

    private var tabs: [TopTabItem] {
        [
            TopTabItem(id: 0, title: String(localized: "tab.chat", defaultValue: "Chat"), icon: "bubble.left.and.bubble.right.fill", showBadge: store.mentorThreads.contains(where: \.unread)),
            TopTabItem(id: 1, title: String(localized: "mentor.tab.requests", defaultValue: "Requests"), icon: "tray.full.fill"),
            TopTabItem(id: 2, title: String(localized: "mentor.tab.earnings", defaultValue: "Earnings"), icon: "eurosign.circle.fill"),
            TopTabItem(id: 3, title: String(localized: "mentor.tab.profile", defaultValue: "Profile"), icon: "person.crop.circle.fill")
        ]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AltiqBackground()

                if isMentorApproved {
                    ZStack {
                        if loadedTabs.contains(0) || store.mentorTab == 0 {
                            MentorMenteesTab()
                                .opacity(store.mentorTab == 0 ? 1 : 0)
                                .allowsHitTesting(store.mentorTab == 0)
                                .accessibilityHidden(store.mentorTab != 0)
                        }
                        if loadedTabs.contains(1) || store.mentorTab == 1 {
                            MentorRequestsTab()
                                .opacity(store.mentorTab == 1 ? 1 : 0)
                                .allowsHitTesting(store.mentorTab == 1)
                                .accessibilityHidden(store.mentorTab != 1)
                        }
                        if loadedTabs.contains(2) || store.mentorTab == 2 {
                            MentorEarningsTab()
                                .opacity(store.mentorTab == 2 ? 1 : 0)
                                .allowsHitTesting(store.mentorTab == 2)
                                .accessibilityHidden(store.mentorTab != 2)
                        }
                        if loadedTabs.contains(3) || store.mentorTab == 3 {
                            MentorProfileTab()
                                .opacity(store.mentorTab == 3 ? 1 : 0)
                                .allowsHitTesting(store.mentorTab == 3)
                                .accessibilityHidden(store.mentorTab != 3)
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
                                            loadedTabs.insert(newVal)
                                            store.mentorTab = newVal
                                        }
                                    )
                                )
                            }
                            .padding(.bottom, 6)
                            .modifier(BlendedTopHeaderBackdrop())
                        }
                    }
                } else {
                    PendingMentorChecklistView()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                if isMentorApproved {
                    loadedTabs.insert(store.mentorTab)
                }
            }
            .onChange(of: store.mentorTab) { _, newTab in
                if isMentorApproved {
                    loadedTabs.insert(newTab)
                }
            }
            .onChange(of: store.accountStatus) { _, newStatus in
                if newStatus == "approved" {
                    loadedTabs.insert(store.mentorTab)
                }
            }
        }
        .tint(.crimzon)
        .preferredColorScheme(.light)
    }
}

private struct PendingMentorChecklistView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var isRefreshing = false
    @State private var showDeleteAccountSheet = false

    private var hasStudentID: Bool {
        !(store.studentIdUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        BTDTLogoMark(size: 20)
                        Text("BTDT")
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                        Text(String(localized: "role_gate.mentor_badge", defaultValue: "MENTOR"))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.crimzon)
                    }
                    Spacer()
                    Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) {
                        store.signOut()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .buttonStyle(.plain)

                    Button(String(localized: "account.delete.action", defaultValue: "Delete Account"), role: .destructive) {
                        showDeleteAccountSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red.opacity(0.8))
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
                .sheet(isPresented: $showDeleteAccountSheet) {
                    DeleteAccountSheet()
                        .environmentObject(store)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(
                            String(localized: "mentor.pending.title", defaultValue: "Mentor Verification Pending"),
                            systemImage: "clock.badge.exclamationmark"
                        )
                        .font(.headline)
                        .foregroundStyle(.orange)
                        Spacer()
                        Text(String(localized: "mentor.pending.badge", defaultValue: "PENDING"))
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    Text(
                        String(
                            localized: "mentor.pending.subtitle",
                            defaultValue: "Mentor Studio tabs (Chat, Requests, Earnings, Profile) unlock automatically once an admin approves your mentor account."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.surfaceBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "mentor.pending.checklist_header", defaultValue: "VERIFICATION CHECKLIST"))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)

                    checklistRow(
                        title: String(localized: "mentor.pending.step_profile", defaultValue: "Mentor profile details submitted"),
                        done: store.mentorOnboarded
                    )
                    checklistRow(
                        title: String(localized: "mentor.pending.step_id", defaultValue: "Student ID uploaded for admin review"),
                        done: hasStudentID
                    )
                    checklistRow(
                        title: String(localized: "mentor.pending.step_edu", defaultValue: "Academic verification confirmed (OTP or Admin ID check)"),
                        done: store.mentorVerified
                    )
                    checklistRow(
                        title: String(localized: "mentor.pending.step_approval", defaultValue: "Admin account approval"),
                        done: store.accountStatus == "approved"
                    )
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.surfaceBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                MentorVerificationCard()

                Button {
                    guard !isRefreshing else { return }
                    isRefreshing = true
                    Task {
                        defer { isRefreshing = false }
                        await store.loadFromSupabase()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isRefreshing {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(String(localized: "mentor.pending.refresh", defaultValue: "Refresh Approval Status"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRefreshing)
            }
            .padding()
        }
    }

    private func checklistRow(title: String, done: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? .green : .secondary)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(done ? .primary : .secondary)
            Spacer()
        }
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

    private func localizedFilterLabel(_ item: String) -> String {
        switch item {
        case "All": return String(localized: "common.filter.all", defaultValue: "All")
        case "Pending": return String(localized: "booking.status.pending", defaultValue: "Pending")
        case "Accepted": return String(localized: "booking.status.accepted", defaultValue: "Accepted")
        case "Completed": return String(localized: "booking.status.completed", defaultValue: "Completed")
        default: return item
        }
    }

    private func localizedStatusLabel(_ status: String) -> String {
        switch status.lowercased() {
        case "pending": return String(localized: "booking.status.pending", defaultValue: "Pending")
        case "accepted", "confirmed": return String(localized: "booking.status.accepted", defaultValue: "Accepted")
        case "completed": return String(localized: "booking.status.completed", defaultValue: "Completed")
        case "declined": return String(localized: "booking.status.declined", defaultValue: "Declined")
        case "cancelled": return String(localized: "booking.status.cancelled", defaultValue: "Cancelled")
        default: return status.capitalized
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
            requestError = String(localized: "mentor.requests.error.student_unavailable", defaultValue: "Could not open chat: student profile unavailable.")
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
                    requestError = String(localized: "mentor.requests.error.open_chat_retry", defaultValue: "Could not open chat. Please try again.")
                }
            } catch {
                requestError = String(localized: "mentor.requests.error.open_chat_detail", defaultValue: "Could not open chat: \(error.localizedDescription)")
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
                requestError = String(localized: "mentor.requests.error.update_booking", defaultValue: "Could not update booking: \(error.localizedDescription)")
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
                            Text(String(localized: "mentor.pending_banner", defaultValue: "Pending Admin Review — your mentor profile becomes visible to students once approved."))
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
                            Button(localizedFilterLabel(item)) {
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
                        Text(String(localized: "mentor.requests.empty", defaultValue: "No booking requests yet."))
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
                                Label(localizedStatusLabel(req.status), systemImage: iconForStatus(req.status))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            // Editorial Action Row
                            if req.status == "pending" {
                                HStack {
                                    Button {
                                        updateRequestStatus(req, newLocal: "declined", newRemote: "cancelled")
                                    } label: {
                                        Text(String(localized: "mentor.requests.action.decline", defaultValue: "Decline"))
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
                                            Text(String(localized: "mentor.requests.action.accept", defaultValue: "Accept"))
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
                                        Text(String(localized: "booking.status.accepted", defaultValue: "Accepted"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                    Spacer()
                                    Button(String(localized: "home.recent_activity.open_chat", defaultValue: "Open Chat")) {
                                        openChat(for: req)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.crimzon.opacity(0.16))
                                    .foregroundStyle(Color.crimzon)
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)

                                    Button(String(localized: "mentor.requests.action.mark_completed", defaultValue: "Mark Completed")) {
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
                                    Text(req.status == "completed"
                                         ? (req.priceEur > 0
                                            ? String(localized: "mentor.requests.completed_earnings", defaultValue: "Completed · Added to Earnings")
                                            : String(localized: "mentor.requests.completed_verified", defaultValue: "Completed · Verified Session"))
                                         : localizedStatusLabel(req.status))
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
                checklistError = String(localized: "mentor.checklist.error.delete", defaultValue: "Could not delete checklist item: \(error.localizedDescription)")
            }
        }
    }

    var body: some View {
        List {
            Section(String(localized: "mentor.checklist.section", defaultValue: "Mentee Checklist")) {
                    Button {
                        showChecklistSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checklist")
                                .foregroundStyle(Color.crimzon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "mentor.checklist.add_title", defaultValue: "Add Custom Checklist Item"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(String(localized: "mentor.checklist.add_subtitle", defaultValue: "Send tailored docs, flight, or eSIM plan to mentee"))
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
                                Text("\(task.updatedByMentor) · \(task.phase.localizedTitle)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(task.isDone ? String(localized: "common.done", defaultValue: "Done") : String(localized: "booking.status.pending", defaultValue: "Pending"))
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((task.isDone ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                                .foregroundStyle(task.isDone ? .green : .orange)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(String(localized: "common.delete", defaultValue: "Delete"), role: .destructive) {
                                deleteAssignedTask(task)
                            }
                        }
                    }
                }

                Section(String(localized: "mentor.mentees.conversations_section", defaultValue: "Active Mentee Conversations")) {
                    if store.mentorThreads.isEmpty {
                        Text(String(localized: "mentor.mentees.conversations_empty", defaultValue: "No active mentee conversations yet."))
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
                        Section(String(localized: "mentor.checklist.for_mentee", defaultValue: "For Mentee")) {
                            if menteeOptions.isEmpty {
                                Text(String(localized: "mentor.checklist.no_mentees", defaultValue: "No mentees in active chats yet."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Picker(String(localized: "mentor.checklist.mentee_picker", defaultValue: "Mentee"), selection: $checklistRecipient) {
                                    ForEach(menteeOptions, id: \.1) { name, uid in
                                        Text(name).tag(uid)
                                    }
                                }
                            }
                        }
                        Section(String(localized: "mentor.checklist.phase", defaultValue: "Phase")) {
                            Picker(String(localized: "mentor.checklist.phase", defaultValue: "Phase"), selection: $checklistPhase) {
                                ForEach(KitPhase.allCases, id: \.self) { phase in
                                    Text(phase.localizedTitle).tag(phase)
                                }
                            }
                        }
                        Section(String(localized: "mentor.checklist.item_details", defaultValue: "Item Details")) {
                            TextField(String(localized: "mentor.checklist.title_placeholder", defaultValue: "Title (e.g. Best eSIM Plan / Apostille Docs)"), text: $checklistTitle)
                            TextField(String(localized: "mentor.checklist.note_placeholder", defaultValue: "Personalized recommendation & budget note..."), text: $checklistNote, axis: .vertical)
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
                            Button(isSendingChecklist ? String(localized: "common.sending", defaultValue: "Sending...") : String(localized: "mentor.checklist.send_button", defaultValue: "Send to Mentee Checklist")) {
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
                                            subtitle: String(localized: "mentor.checklist.default_subtitle", defaultValue: "Customized by your mentor"),
                                            note: n.isEmpty ? String(localized: "mentor.checklist.default_note", defaultValue: "Tailored to your move & budget.") : n,
                                            recipientEmail: checklistRecipient
                                        )
                                        checklistTitle = ""
                                        checklistNote = ""
                                        showChecklistSheet = false
                                    } catch {
                                        checklistError = String(localized: "mentor.checklist.error.send", defaultValue: "Could not send item: \(error.localizedDescription)")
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
                    .navigationTitle(String(localized: "mentor.checklist.nav_title", defaultValue: "New Checklist Item"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "common.cancel", defaultValue: "Cancel")) { showChecklistSheet = false }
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
                                Text(String(localized: "mentor.earnings.ledger_badge", defaultValue: "BOOKING LEDGER · FREE BETA"))
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(Color.crimzon)
                                Spacer()
                                Label(String(localized: "mentor.earnings.completed_only", defaultValue: "Completed Only"), systemImage: "checkmark.seal.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }

                            HStack(alignment: .lastTextBaseline) {
                                Text("€\(totalBalanceEur).00")
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                Spacer()
                                HStack(spacing: 4) {
                                    let completedCount = completedPayouts.count
                                    Text(String(localized: "mentor.earnings.completed_count", defaultValue: "\(completedCount) completed"))
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            }

                            Text(String(localized: "mentor.earnings.beta_notice", defaultValue: "Payments and payouts are disabled during Free Beta. Sessions are free (€0) and only completed sessions appear here."))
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
                        Text(String(localized: "mentor.services.header", defaultValue: "BOOKABLE SERVICES"))
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(String(localized: "mentor.services.subtitle", defaultValue: "Control which tiers students can book on your profile."))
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
                        title: String(localized: "service.async.title", defaultValue: "Async Q&A"),
                        subtitle: String(localized: "service.async.subtitle", defaultValue: "Voice & text replies within 24h"),
                        price: String(localized: "service.free_beta", defaultValue: "Free (Beta)"),
                        isOn: store.acceptAsync,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptAsync) }
                    )

                    ServiceToggleCard(
                        icon: "video.fill",
                        title: String(localized: "service.call.title", defaultValue: "1-on-1 Video Call"),
                        subtitle: String(localized: "service.call.subtitle", defaultValue: "30-min live screen-share session"),
                        price: String(localized: "service.free_beta", defaultValue: "Free (Beta)"),
                        isOn: store.acceptCalls,
                        isDisabled: isSavingSettings,
                        onToggle: { toggleService(\.acceptCalls) }
                    )

                    ServiceToggleCard(
                        icon: "airplane.arrival",
                        title: String(localized: "service.concierge.title", defaultValue: "Airport Concierge"),
                        subtitle: String(localized: "service.concierge.subtitle", defaultValue: "Meet at arrivals & transit setup"),
                        price: String(localized: "service.free_beta", defaultValue: "Free (Beta)"),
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
                        let totalCompleted = completedPayouts.count
                        Section(String(localized: "mentor.earnings.sessions_section", defaultValue: "Completed Sessions (\(totalCompleted) Total)")) {
                            if completedPayouts.isEmpty {
                                Text(String(localized: "mentor.earnings.no_completed", defaultValue: "No completed sessions yet."))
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
                    .navigationTitle(String(localized: "mentor.earnings.verified_sessions_title", defaultValue: "Verified Sessions"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "common.done", defaultValue: "Done")) { showSessionsBreakdown = false }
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
    @State private var showDeleteAccountSheet = false
    @State private var activeLegalDoc: LegalDocument? = nil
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
            reviewsError = String(localized: "mentor.reviews.error.load", defaultValue: "Could not load reviews: \(error.localizedDescription)")
        }
    }

    private static let reviewISOFracFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let reviewISOPlainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let reviewDisplayFormatter: DateFormatter = {
        let out = DateFormatter()
        out.dateStyle = .medium
        out.timeStyle = .none
        return out
    }()

    private static let campusTimeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private func formatReviewDate(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        guard let date = Self.reviewISOFracFormatter.date(from: iso) ?? Self.reviewISOPlainFormatter.date(from: iso) else { return "" }
        return Self.reviewDisplayFormatter.string(from: date)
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
        Self.campusTimeFormatter.timeZone = TimeZone.current
        return Self.campusTimeFormatter.string(from: date)
    }

    private var summaryHours: String {
        let ordered = weekDays.filter { store.availableDays.contains($0) }
        let dayLabel = ordered.isEmpty ? "No days" : (ordered.count == 5 && ordered == ["Mon", "Tue", "Wed", "Thu", "Fri"] ? "Mon–Fri" : ordered.joined(separator: ", "))
        let abbr = TimeZone.current.abbreviation() ?? ""
        return "\(dayLabel) · \(formatCampusTime(store.mentorStartTime))–\(formatCampusTime(store.mentorEndTime)) \(abbr)"
    }

    private static let homeCountries: [String] = {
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
                                } else if let url = SupabaseService.validatedAvatarURL(mentorRemoteAvatar) {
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
                                Text(String(localized: "common.edit", defaultValue: "Edit"))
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
                                        let compressed = try SupabaseService.shared.strictNormalizedJPEGData(from: raw, maxDimension: 600, quality: 0.78)
                                        if let uploadedUrl = try await SupabaseService.shared.uploadAvatar(imageData: compressed) {
                                            store.avatarUrl = uploadedUrl
                                        } else if SupabaseConfig.isConfigured {
                                            profileSaveError = String(localized: "onboarding.error.photo_upload_failed", defaultValue: "Could not upload profile photo. Please try again.")
                                            return
                                        }
                                        store.saveMentorPhoto(compressed)
                                        profileSaveError = nil
                                    }
                                } catch {
                                    profileSaveError = String(localized: "onboarding.error.photo_upload_detail", defaultValue: "Photo upload failed: \(error.localizedDescription)")
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(store.userName.isEmpty ? String(localized: "role.mentor", defaultValue: "Mentor") : store.userName)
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
                                    Text(store.mentorAura > 0
                                         ? String(localized: "mentor.profile.aura_score", defaultValue: "Aura \(store.mentorAura)/100")
                                         : String(localized: "mentor.profile.new_aura", defaultValue: "New Mentor · Aura 0"))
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
                        TextField(String(localized: "mentor.profile.about_placeholder", defaultValue: "About me"), text: $store.mentorBio, axis: .vertical)
                            .font(.caption)
                            .lineLimit(2...5)
                            .focused($aboutFocused)
                    } else {
                        Text(store.mentorBio.isEmpty ? String(localized: "mentor.profile.about_empty", defaultValue: "Tap Edit to add a short bio for incoming students.") : store.mentorBio)
                            .font(.caption)
                            .foregroundStyle(store.mentorBio.isEmpty ? Color.secondary : .primary)
                            .lineLimit(3)
                    }
                } header: {
                    HStack {
                        Text(String(localized: "mentor.profile.section.about", defaultValue: "Profile & About Me"))
                        Spacer()
                        Button(isEditingAbout ? String(localized: "common.save", defaultValue: "Save") : String(localized: "common.edit", defaultValue: "Edit")) {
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
                        Picker(String(localized: "mentor_verify.field.home_country", defaultValue: "Home Country"), selection: $store.mentorHomeCountry) {
                            ForEach(Self.homeCountries, id: \.self) { Text($0).tag($0) }
                        }
                        Picker(String(localized: "mentor.profile.field.study_country", defaultValue: "Study Country"), selection: $store.mentorHostCountry) {
                            ForEach(UniversityCatalog.countries, id: \.self) { Text($0).tag($0) }
                        }
                        .onChange(of: store.mentorHostCountry) { _, newCountry in
                            if let first = UniversityCatalog.universities(in: newCountry).first {
                                store.mentorUniversity = first.name
                            }
                        }
                        Picker(String(localized: "mentor_verify.field.host_university", defaultValue: "Host University"), selection: $store.mentorUniversity) {
                            ForEach(UniversityCatalog.universities(in: store.mentorHostCountry)) { u in
                                Text(u.name).tag(u.name)
                            }
                        }
                        TextField(String(localized: "mentor.profile.field.degree", defaultValue: "Course / Degree & Year"), text: $store.mentorDegree)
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
                        Text(String(localized: "mentor.profile.section.origin", defaultValue: "Origin & Campus"))
                        Spacer()
                        Button(isEditingOrigin ? String(localized: "common.save", defaultValue: "Save") : String(localized: "common.edit", defaultValue: "Edit")) {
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
                            TextField(String(localized: "mentor.profile.field.language_placeholder", defaultValue: "Type a language (e.g. Spanish)"), text: $languageInput)
                                .autocorrectionDisabled()
                                .onSubmit { addLanguage(languageSuggestions.first ?? languageInput) }
                            Button(String(localized: "common.add", defaultValue: "Add")) {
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
                        Text(String(localized: "mentor.profile.section.languages", defaultValue: "Languages Known"))
                        Spacer()
                        Button(isEditingLanguages ? String(localized: "common.save", defaultValue: "Save") : String(localized: "common.edit", defaultValue: "Edit")) {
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
                        Text(String(localized: "mentor.profile.section.availability", defaultValue: "Availability & Calendar"))
                        Spacer()
                        Button(String(localized: "common.edit", defaultValue: "Edit")) { showAvailabilitySheet = true }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.crimzon)
                            .textCase(nil)
                    }
                }

                // Account & Legal
                Section(String(localized: "settings.section.account_legal", defaultValue: "Account & Legal")) {
                    Button {
                        activeLegalDoc = .privacy
                    } label: {
                        HStack {
                            Label(String(localized: "auth.legal.privacy_title", defaultValue: "Privacy Policy"), systemImage: "hand.raised.fill")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        activeLegalDoc = .terms
                    } label: {
                        HStack {
                            Label(String(localized: "auth.legal.terms_title", defaultValue: "Terms of Service"), systemImage: "doc.text.fill")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        showDeleteAccountSheet = true
                    } label: {
                        Label(String(localized: "account.delete.action", defaultValue: "Delete Account"), systemImage: "trash")
                            .foregroundStyle(.red)
                    }
                }
            }
            .listSectionSpacing(8)
            .sheet(isPresented: $showDeleteAccountSheet) {
                DeleteAccountSheet()
                    .environmentObject(store)
            }
            .sheet(item: $activeLegalDoc) { doc in
                LegalDocumentSheet(doc: doc) { activeLegalDoc = nil }
            }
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
                                Text(String(localized: "mentor.reviews.empty", defaultValue: "No mentee reviews yet."))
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
                            Text(String(localized: "mentor.reviews.section_header", defaultValue: "Recent Mentee Reviews (Out of 10)"))
                        } footer: {
                            Text(String(localized: "mentor.reviews.section_footer", defaultValue: "Aura uses a damped average across completed-session reviews so consistent ratings build higher scores."))
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle(String(localized: "mentor.reviews.nav_title", defaultValue: "Aura · \(store.mentorAura)/100"))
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
                            Button(String(localized: "common.done", defaultValue: "Done")) { showAuraReviews = false }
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
                        Section(String(localized: "mentor.availability.days_section", defaultValue: "Available Days")) {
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

                        let localTz = TimeZone.current.abbreviation() ?? String(localized: "mentor.availability.local_tz", defaultValue: "Local")
                        Section(String(localized: "mentor.availability.hours_section", defaultValue: "Available Hours (Your Local Time · \(localTz))")) {
                            DatePicker(String(localized: "mentor.availability.from", defaultValue: "From"), selection: $store.mentorStartTime, displayedComponents: .hourAndMinute)
                            DatePicker(String(localized: "mentor.availability.to", defaultValue: "To"), selection: $store.mentorEndTime, displayedComponents: .hourAndMinute)
                        }

                        Section {
                            Toggle(String(localized: "mentor.availability.show_online", defaultValue: "Show as Online"), isOn: Binding(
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
                            Toggle(String(localized: "mentor.availability.sync_calendar", defaultValue: "Sync Apple Calendar"), isOn: Binding(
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
                                                // Enable calendar_connected first so Migration 038's mentor_busy_slots
                                                // INSERT RLS policy (requiring calendar_connected = true) permits the sync.
                                                try await SupabaseService.shared.saveProfileDetails(calendarConnected: true)
                                                do {
                                                    try await SupabaseService.shared.replaceMyBusySlots(busy)
                                                } catch {
                                                    try? await SupabaseService.shared.saveProfileDetails(calendarConnected: false)
                                                    throw error
                                                }
                                                store.calendarConnected = true
                                            } catch {
                                                store.calendarConnected = false
                                                availabilityError = error.localizedDescription
                                            }
                                        } else {
                                            do {
                                                // Updating calendar_connected = false also triggers server-side deletion
                                                // of mentor_busy_slots (Migration 038); clearMyBusySlots() runs as defense-in-depth.
                                                try await SupabaseService.shared.saveProfileDetails(calendarConnected: false)
                                                try? await SupabaseService.shared.clearMyBusySlots()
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
                            Text(String(localized: "mentor.availability.status_calendar_header", defaultValue: "Status & Calendar"))
                        } footer: {
                            Text(String(localized: "mentor.availability.status_calendar_footer", defaultValue: "When enabled, BTDT hides your busy Apple Calendar times from student booking slots for the next 14 days. Event titles are never stored."))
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
                    .navigationTitle(String(localized: "mentor.availability.nav_title", defaultValue: "Availability"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(isSavingAvailability ? String(localized: "common.saving", defaultValue: "Saving...") : String(localized: "common.done", defaultValue: "Done")) {
                                guard !isSavingAvailability && !isSyncingCalendar else { return }
                                if minutesSinceMidnight(store.mentorEndTime) <= minutesSinceMidnight(store.mentorStartTime) {
                                    availabilityError = String(localized: "mentor.availability.error.end_before_start", defaultValue: "End time must be later than start time.")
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
                            .disabled(isSavingAvailability || isSyncingCalendar)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.large])
                .preferredColorScheme(.light)
            }
    }
}
