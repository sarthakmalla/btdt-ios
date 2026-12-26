import SwiftUI

private struct AdminSignedImage: View {
    let profileId: String
    var onVersionLoaded: (String?) -> Void = { _ in }
    @State private var imageData: Data?
    @State private var failed = false

    private func load() async {
        failed = false
        imageData = nil
        onVersionLoaded(nil)
        guard let canonicalUrl = SupabaseService.canonicalMentorIDStorageURL(forProfileId: profileId) else {
            self.failed = true
            return
        }
        do {
            // Capture object version before and after downloading bytes so the displayed image
            // is bound to an exact, unswapped storage.objects version token (F1/F5).
            guard let versionBefore = try await SupabaseService.shared.fetchMentorIDVersion(profileId: profileId) else {
                self.failed = true
                return
            }
            let data = try await SupabaseService.shared.fetchAuthenticatedData(from: canonicalUrl)
            guard UIImage(data: data) != nil else {
                self.failed = true
                return
            }
            guard let versionAfter = try await SupabaseService.shared.fetchMentorIDVersion(profileId: profileId),
                  versionAfter == versionBefore else {
                self.failed = true
                return
            }
            self.imageData = data
            onVersionLoaded(versionAfter)
        } catch {
            self.failed = true
        }
    }

    var body: some View {
        Group {
            if let imageData, let uiImg = UIImage(data: imageData) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if failed {
                Button(String(localized: "admin.retry_id_preview", defaultValue: "Tap to retry Student ID preview")) {
                    Task { await load() }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            } else {
                ProgressView().frame(height: 60)
            }
        }
        .task(id: profileId) {
            guard imageData == nil else { return }
            await load()
        }
    }
}

struct AdminView: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var supabase = SupabaseService.shared
    @State private var isAdminVerified = false
    @State private var isVerifyingAdmin = true
    @State private var pendingProfiles: [RemoteProfile] = []
    @State private var allProfiles: [RemoteProfile] = []
    @State private var peerGroups: [RemotePeerGroup] = []
    @State private var pendingGroups: [RemoteGroupMembership] = []
    @State private var isLoading = false
    @State private var busyActionId: String? = nil
    @State private var idVisuallyVerifiedIds: Set<String> = []
    @State private var loadedIdVersions: [String: String] = [:]
    @State private var statusMessage: String?
    @State private var showCreateGroup = false
    @State private var newGroupName = ""
    @State private var newGroupUni = "TU Munich"
    @State private var newGroupHome = "India"
    @State private var createGroupError: String? = nil

    var body: some View {
        Group {
            if isAdminVerified && store.isAdmin {
                List {
                if !SupabaseConfig.isConfigured {
                    Section {
                        Label(String(localized: "admin.supabase_not_configured", defaultValue: "Supabase keys not configured yet. See docs/SERVER_SETUP.md."), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().tint(Color.crimzon)
                            Text(String(localized: "admin.loading_records", defaultValue: "Loading admin records..."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                let pendingCount = pendingProfiles.count
                Section(String(localized: "admin.section.pending_users", defaultValue: "Pending Students & Mentors (\(pendingCount))")) {
                    if pendingProfiles.isEmpty {
                        Text(String(localized: "admin.empty.pending_approvals", defaultValue: "No pending approvals"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pendingProfiles) { profile in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(profile.full_name.isEmpty ? (profile.email ?? "") : profile.full_name)
                                        .font(.headline)
                                    Spacer()
                                    Text(profile.role.uppercased())
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.crimzon.opacity(0.15), in: Capsule())
                                }
                                Text(profile.email ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let uni = profile.target_university, !uni.isEmpty {
                                    Text("\(profile.home_country ?? "") → \(uni)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if let edu = profile.edu_email?.trimmingCharacters(in: .whitespacesAndNewlines), !edu.isEmpty {
                                    if profile.edu_verified == true {
                                        Label(String(localized: "admin.edu_verified_otp", defaultValue: "Verified Academic Email: \(edu)"), systemImage: "checkmark.seal.fill")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.green)
                                    } else {
                                        Label(String(localized: "admin.edu_unverified", defaultValue: "Academic Email (Unverified — Admin Review): \(edu)"), systemImage: "envelope.badge")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                if let idUrlStr = profile.student_id_url, !idUrlStr.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Label(
                                            String(localized: "admin.student_id_card", defaultValue: "Student ID Card Verification"),
                                            systemImage: "person.text.rectangle"
                                        )
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.crimzon)

                                        AdminSignedImage(profileId: profile.id) { version in
                                            recordLoadedIdVersion(version, for: profile.id)
                                        }

                                        if profile.edu_verified != true {
                                            Toggle(isOn: idVerifiedBinding(for: profile.id)) {
                                                Text(String(localized: "admin.checkbox.id_visually_verified", defaultValue: "ID visually verified"))
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .tint(.green)
                                            .disabled(busyActionId == profile.id || loadedIdVersions[profile.id] == nil)
                                        }
                                    }
                                    .padding(.top, 2)
                                }
                                HStack(spacing: 12) {
                                    Button(String(localized: "admin.action.approve", defaultValue: "Approve")) {
                                        Task { await approveProfile(profile, asMentor: false) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)
                                    .disabled(busyActionId == profile.id)

                                    Button(String(localized: "admin.action.approve_mentor", defaultValue: "Approve as Mentor")) {
                                        Task { await approveProfile(profile, asMentor: true) }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(busyActionId == profile.id)

                                    Button(String(localized: "admin.action.reject", defaultValue: "Reject")) {
                                        Task { await rejectProfile(profile) }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                    .disabled(busyActionId == profile.id)
                                }
                                .font(.caption)
                                .padding(.top, 4)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                let pendingGroupCount = pendingGroups.count
                Section(String(localized: "admin.section.pending_groups", defaultValue: "Pending Group Join Requests (\(pendingGroupCount))")) {
                    if pendingGroups.isEmpty {
                        Text(String(localized: "admin.empty.pending_groups", defaultValue: "No pending group requests"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pendingGroups) { req in
                            HStack {
                                let userName = allProfiles.first(where: { $0.id == req.user_id }).map { $0.full_name.isEmpty ? ($0.email ?? "") : $0.full_name } ?? String(req.user_id.prefix(8))
                                let groupName = peerGroups.first(where: { $0.id == req.group_id })?.name ?? String(req.group_id.prefix(8))
                                VStack(alignment: .leading) {
                                    Text(userName)
                                        .font(.subheadline.bold())
                                    Text(groupName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(String(localized: "admin.action.approve", defaultValue: "Approve")) {
                                    Task { await updateGroup(req.id, status: "approved") }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .font(.caption)
                                .disabled(busyActionId == req.id)

                                Button(String(localized: "admin.action.reject", defaultValue: "Reject")) {
                                    Task { await updateGroup(req.id, status: "rejected") }
                                }
                                .buttonStyle(.bordered)
                                .tint(.red)
                                .font(.caption)
                                .disabled(busyActionId == req.id)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        showCreateGroup = true
                    } label: {
                        Label(String(localized: "admin.action.create_group", defaultValue: "Create Campus Peer Group"), systemImage: "plus.circle.fill")
                            .foregroundStyle(Color.crimzon)
                    }
                    ForEach(peerGroups) { grp in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(grp.name).font(.subheadline.weight(.semibold))
                            Text("\(grp.home_country) → \(grp.university)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    let groupCount = peerGroups.count
                    Text(String(localized: "admin.section.peer_groups", defaultValue: "Peer Groups (\(groupCount))"))
                }

                let allUsersCount = allProfiles.count
                Section(String(localized: "admin.section.all_users", defaultValue: "All Users (\(allUsersCount))")) {
                    ForEach(allProfiles) { user in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(user.full_name.isEmpty ? (user.email ?? "") : user.full_name)
                                        .font(.subheadline.bold())
                                    Text("\(user.role.uppercased()) • \(user.status.uppercased())")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if user.edu_verified == true {
                                    Label(String(localized: "admin.badge.edu_verified", defaultValue: "Verified"), systemImage: "checkmark.seal.fill")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.green)
                                }
                            }
                            if let edu = user.edu_email?.trimmingCharacters(in: .whitespacesAndNewlines), !edu.isEmpty {
                                Text(edu)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let idUrlStr = user.student_id_url, !idUrlStr.isEmpty {
                                DisclosureGroup {
                                    VStack(alignment: .leading, spacing: 8) {
                                        AdminSignedImage(profileId: user.id) { version in
                                            recordLoadedIdVersion(version, for: user.id)
                                        }
                                        .padding(.top, 4)
                                        if user.edu_verified != true {
                                            Toggle(isOn: idVerifiedBinding(for: user.id)) {
                                                Text(String(localized: "admin.checkbox.id_visually_verified", defaultValue: "ID visually verified"))
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .tint(.green)
                                            .disabled(busyActionId == user.id || loadedIdVersions[user.id] == nil)
                                        }
                                    }
                                } label: {
                                    Label(
                                        user.edu_verified == true
                                            ? String(localized: "admin.student_id_reviewed", defaultValue: "Student ID Card (Verified)")
                                            : String(localized: "admin.student_id_pending_review", defaultValue: "Student ID Card — Tap to Review"),
                                        systemImage: "person.text.rectangle"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(user.edu_verified == true ? .green : Color.crimzon)
                                }
                            }
                            if user.role != "admin" {
                                HStack(spacing: 8) {
                                    if user.edu_verified != true, !(user.student_id_url ?? "").isEmpty {
                                        Button(String(localized: "admin.action.verify_id", defaultValue: "Verify ID")) {
                                            Task { await verifyStudentID(user) }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.blue)
                                        .font(.caption)
                                        .disabled(busyActionId == user.id || !idVisuallyVerifiedIds.contains(user.id) || loadedIdVersions[user.id] == nil)
                                    }
                                    if user.status != "approved" {
                                        Button(String(localized: "admin.action.approve", defaultValue: "Approve")) {
                                            Task { await approveProfile(user, asMentor: user.role == "mentor") }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.green)
                                        .font(.caption)
                                        .disabled(busyActionId == user.id)
                                    }
                                    if user.role == "student" {
                                        Button(String(localized: "admin.action.make_mentor", defaultValue: "Make Mentor")) {
                                            Task { await approveProfile(user, asMentor: true) }
                                        }
                                        .buttonStyle(.bordered)
                                        .font(.caption)
                                        .disabled(busyActionId == user.id)
                                    } else if user.role == "mentor" {
                                        Button(String(localized: "admin.action.set_student", defaultValue: "Set Student")) {
                                            Task { await demoteToStudent(user) }
                                        }
                                        .buttonStyle(.bordered)
                                        .font(.caption)
                                        .disabled(busyActionId == user.id)
                                    }
                                    if user.status != "rejected" {
                                        Button(String(localized: "admin.action.reject", defaultValue: "Reject")) {
                                            Task { await rejectProfile(user) }
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.red)
                                        .font(.caption)
                                        .disabled(busyActionId == user.id)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .sheet(isPresented: $showCreateGroup) {
                NavigationStack {
                    Form {
                        Section(String(localized: "admin.new_group.section", defaultValue: "New Campus Peer Group")) {
                            TextField(String(localized: "admin.new_group.name_placeholder", defaultValue: "Group Name (e.g. India → TU Munich Fall 26)"), text: $newGroupName)
                            TextField(String(localized: "mentor_verify.field.home_country", defaultValue: "Home Country"), text: $newGroupHome)
                            Picker(String(localized: "admin.new_group.university", defaultValue: "University"), selection: $newGroupUni) {
                                ForEach(UniversityCatalog.all.map(\.name), id: \.self) { Text($0).tag($0) }
                            }
                        }
                        if let createGroupError {
                            Section {
                                Text(createGroupError)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                        }
                        Section {
                            Button(busyActionId == "create_group"
                                   ? String(localized: "admin.new_group.creating", defaultValue: "Creating...")
                                   : String(localized: "admin.new_group.create_button", defaultValue: "Create Group")) {
                                let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let home = newGroupHome.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, !home.isEmpty, busyActionId == nil else { return }
                                busyActionId = "create_group"
                                createGroupError = nil
                                Task {
                                    defer { busyActionId = nil }
                                    do {
                                        _ = try await supabase.createPeerGroup(name: name, university: newGroupUni, homeCountry: home)
                                        newGroupName = ""
                                        createGroupError = nil
                                        showCreateGroup = false
                                        await loadData(clearStatus: false)
                                        await store.loadFromSupabase()
                                    } catch {
                                        createGroupError = error.localizedDescription
                                    }
                                }
                            }
                            .foregroundStyle(Color.crimzon)
                            .disabled(
                                busyActionId == "create_group"
                                || newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || newGroupHome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                    .onAppear { createGroupError = nil }
                    .scrollContentBackground(.hidden)
                    .background(AltiqBackground())
                    .navigationTitle(String(localized: "admin.new_group.nav_title", defaultValue: "New Peer Group"))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                                createGroupError = nil
                                showCreateGroup = false
                            }
                            .foregroundStyle(Color.crimzon)
                        }
                        .hideGlassBackground()
                    }
                }
                .presentationDetents([.medium])
                .preferredColorScheme(.light)
            }
        .refreshable {
            await loadData()
        }
        .scrollContentBackground(.hidden)
            } else {
                VStack(spacing: 12) {
                    if isVerifyingAdmin {
                        ProgressView()
                            .tint(Color.crimzon)
                        Text(String(localized: "admin.verifying_access", defaultValue: "Verifying admin access..."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "lock.shield")
                            .font(.largeTitle)
                            .foregroundStyle(Color.crimzon)
                        Text(String(localized: "admin.access_unavailable", defaultValue: "Admin access unavailable."))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AltiqBackground())
            }
        }
        .navigationTitle(String(localized: "admin.console_title", defaultValue: "Admin Console"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { await loadData() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                }
                .disabled(isLoading || !isAdminVerified || !store.isAdmin)
                .accessibilityLabel(String(localized: "common.refresh", defaultValue: "Refresh"))
            }
            .hideGlassBackground()

            ToolbarItem(placement: .topBarTrailing) {
                Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) {
                    store.signOut()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
            }
            .hideGlassBackground()
        }
        .task {
            await loadData()
        }
    }

    private func loadData(clearStatus: Bool = true) async {
        isLoading = true
        if !isAdminVerified { isVerifyingAdmin = true }
        if clearStatus { statusMessage = nil }
        defer { isLoading = false }
        // Verify fresh server-side admin status before fetching any admin lists.
        do {
            guard let me = try await supabase.fetchMyProfile() else {
                isAdminVerified = false
                isVerifyingAdmin = false
                store.isAdmin = false
                pendingProfiles = []
                allProfiles = []
                peerGroups = []
                pendingGroups = []
                dismiss()
                return
            }
            store.applyRemoteProfile(me)
            guard me.role == "admin" && me.status == "approved" else {
                isAdminVerified = false
                isVerifyingAdmin = false
                pendingProfiles = []
                allProfiles = []
                peerGroups = []
                pendingGroups = []
                dismiss()
                return
            }
            isAdminVerified = true
            isVerifyingAdmin = false
        } catch {
            isAdminVerified = false
            isVerifyingAdmin = false
            store.isAdmin = false
            pendingProfiles = []
            allProfiles = []
            peerGroups = []
            pendingGroups = []
            dismiss()
            return
        }
        do {
            pendingProfiles = try await supabase.fetchPendingProfiles().filter { $0.role != "admin" }
            allProfiles = try await supabase.fetchAllProfiles()
            peerGroups = try await supabase.fetchPeerGroups()
            pendingGroups = try await supabase.fetchPendingGroupMemberships()
        } catch {
            statusMessage = String(localized: "admin.status.load_failed", defaultValue: "Failed to load: \(error.localizedDescription)")
        }
    }

    private func recordLoadedIdVersion(_ version: String?, for profileId: String) {
        if let version, !version.isEmpty {
            if loadedIdVersions[profileId] != version {
                idVisuallyVerifiedIds.remove(profileId)
                loadedIdVersions[profileId] = version
            }
        } else {
            loadedIdVersions.removeValue(forKey: profileId)
            idVisuallyVerifiedIds.remove(profileId)
        }
    }

    private func idVerifiedBinding(for profileId: String) -> Binding<Bool> {
        Binding(
            get: { idVisuallyVerifiedIds.contains(profileId) },
            set: { isOn in
                if isOn, loadedIdVersions[profileId] != nil {
                    idVisuallyVerifiedIds.insert(profileId)
                } else {
                    idVisuallyVerifiedIds.remove(profileId)
                }
            }
        )
    }

    static func resolvedEduVerification(
        for profile: RemoteProfile,
        idVisuallyVerified: Bool,
        loadedIdVersion: String?
    ) -> (eduVerified: Bool?, idVerifiedByAdmin: Bool?, studentIdVerifiedVersion: String?) {
        let hasStudentID = !(profile.student_id_url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let cleanVersion = loadedIdVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let confirmedID = hasStudentID && idVisuallyVerified && !(cleanVersion ?? "").isEmpty
        if confirmedID {
            return (
                eduVerified: true,
                idVerifiedByAdmin: true,
                studentIdVerifiedVersion: cleanVersion
            )
        }
        // Omit edu_verified when not explicitly verifying ID so a stale admin view cannot
        // overwrite a concurrent server OTP verification (F2).
        return (eduVerified: nil, idVerifiedByAdmin: nil, studentIdVerifiedVersion: nil)
    }

    private func approveProfile(_ profile: RemoteProfile, asMentor: Bool) async {
        busyActionId = profile.id
        defer { busyActionId = nil }
        do {
            let targetRole = asMentor ? "mentor" : profile.role
            let decision = Self.resolvedEduVerification(
                for: profile,
                idVisuallyVerified: idVisuallyVerifiedIds.contains(profile.id),
                loadedIdVersion: loadedIdVersions[profile.id]
            )
            try await supabase.updateProfile(
                id: profile.id,
                role: targetRole,
                status: "approved",
                eduVerified: decision.eduVerified,
                idVerifiedByAdmin: decision.idVerifiedByAdmin,
                studentIdVerifiedVersion: decision.studentIdVerifiedVersion
            )
            idVisuallyVerifiedIds.remove(profile.id)
            loadedIdVersions.removeValue(forKey: profile.id)
            pendingProfiles.removeAll { $0.id == profile.id }
            statusMessage = String(localized: "admin.status.approved_user", defaultValue: "Approved \(profile.email ?? "")")
            await loadData(clearStatus: false)
            await store.loadFromSupabase()
        } catch {
            idVisuallyVerifiedIds.remove(profile.id)
            loadedIdVersions.removeValue(forKey: profile.id)
            statusMessage = String(localized: "admin.status.error", defaultValue: "Error: \(error.localizedDescription)")
        }
    }

    private func verifyStudentID(_ profile: RemoteProfile) async {
        let hasStudentID = !(profile.student_id_url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasStudentID,
              idVisuallyVerifiedIds.contains(profile.id),
              let version = loadedIdVersions[profile.id], !version.isEmpty else {
            statusMessage = String(localized: "admin.status.confirm_id_required", defaultValue: "Load the Student ID card and tick 'ID visually verified' first.")
            return
        }
        busyActionId = profile.id
        defer { busyActionId = nil }
        do {
            // Strictly separate visual ID verification from account approval/un-rejection:
            // never mutate `status` here; use Approve to change status.
            try await supabase.updateProfile(
                id: profile.id,
                eduVerified: true,
                idVerifiedByAdmin: true,
                studentIdVerifiedVersion: version
            )
            idVisuallyVerifiedIds.remove(profile.id)
            loadedIdVersions.removeValue(forKey: profile.id)
            statusMessage = String(localized: "admin.status.verified_id", defaultValue: "Verified Student ID for \(profile.email ?? "")")
            await loadData(clearStatus: false)
            await store.loadFromSupabase()
        } catch {
            idVisuallyVerifiedIds.remove(profile.id)
            loadedIdVersions.removeValue(forKey: profile.id)
            statusMessage = String(localized: "admin.status.error", defaultValue: "Error: \(error.localizedDescription)")
        }
    }

    private func demoteToStudent(_ profile: RemoteProfile) async {
        busyActionId = profile.id
        defer { busyActionId = nil }
        do {
            try await supabase.updateProfile(
                id: profile.id,
                role: "student",
                status: "approved",
                eduVerified: false,
                idVerifiedByAdmin: false
            )
            idVisuallyVerifiedIds.remove(profile.id)
            statusMessage = String(localized: "admin.status.switched_student", defaultValue: "Switched \(profile.email ?? "") to student")
            await loadData(clearStatus: false)
            await store.loadFromSupabase()
        } catch {
            statusMessage = String(localized: "admin.status.error", defaultValue: "Error: \(error.localizedDescription)")
        }
    }

    private func rejectProfile(_ profile: RemoteProfile) async {
        busyActionId = profile.id
        defer { busyActionId = nil }
        do {
            try await supabase.updateProfile(id: profile.id, status: "rejected")
            pendingProfiles.removeAll { $0.id == profile.id }
            statusMessage = String(localized: "admin.status.rejected_user", defaultValue: "Rejected \(profile.email ?? "")")
            await loadData(clearStatus: false)
            await store.loadFromSupabase()
        } catch {
            statusMessage = String(localized: "admin.status.error", defaultValue: "Error: \(error.localizedDescription)")
        }
    }

    private func updateGroup(_ id: String, status: String) async {
        busyActionId = id
        defer { busyActionId = nil }
        do {
            try await supabase.updateGroupMembership(id: id, status: status)
            pendingGroups.removeAll { $0.id == id }
            let localizedGroupStatus = status == "approved"
                ? String(localized: "peers.group.status.approved", defaultValue: "Approved")
                : String(localized: "peers.group.status.rejected", defaultValue: "Rejected")
            statusMessage = String(localized: "admin.status.group_updated", defaultValue: "Group request \(localizedGroupStatus)")
            await loadData(clearStatus: false)
            await store.loadFromSupabase()
        } catch {
            statusMessage = String(localized: "admin.status.error", defaultValue: "Error: \(error.localizedDescription)")
        }
    }
}
