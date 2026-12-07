import SwiftUI

struct AdminView: View {
    @EnvironmentObject var store: BTDTStore
    @StateObject private var supabase = SupabaseService.shared
    @State private var pendingProfiles: [RemoteProfile] = []
    @State private var allProfiles: [RemoteProfile] = []
    @State private var peerGroups: [RemotePeerGroup] = []
    @State private var pendingGroups: [RemoteGroupMembership] = []
    @State private var isLoading = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if !SupabaseConfig.isConfigured {
                    Section {
                        Label("Supabase keys not configured yet. See docs/SERVER_SETUP.md.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Pending Students & Mentors (\(pendingProfiles.count))") {
                    if pendingProfiles.isEmpty {
                        Text("No pending approvals")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pendingProfiles) { profile in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(profile.full_name.isEmpty ? profile.email : profile.full_name)
                                        .font(.headline)
                                    Spacer()
                                    Text(profile.role.uppercased())
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.crimzon.opacity(0.15), in: Capsule())
                                }
                                Text(profile.email)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let uni = profile.target_university, !uni.isEmpty {
                                    Text("\(profile.home_country ?? "") → \(uni)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if profile.edu_verified == true {
                                    Label(".edu OTP Verified (\(profile.edu_email ?? ""))", systemImage: "checkmark.seal.fill")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.green)
                                }
                                if let idUrlStr = profile.student_id_url, let idUrl = URL(string: idUrlStr) {
                                    AsyncImage(url: idUrl) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image
                                                .resizable()
                                                .scaledToFit()
                                                .frame(maxHeight: 160)
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                        case .empty:
                                            ProgressView().frame(height: 60)
                                        default:
                                            EmptyView()
                                        }
                                    }
                                }
                                HStack(spacing: 12) {
                                    Button("Approve") {
                                        Task { await approveProfile(profile, asMentor: false) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)

                                    Button("Approve as Mentor") {
                                        Task { await approveProfile(profile, asMentor: true) }
                                    }
                                    .buttonStyle(.bordered)

                                    Button("Reject") {
                                        Task { await rejectProfile(profile) }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                }
                                .font(.caption)
                                .padding(.top, 4)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Pending Group Join Requests (\(pendingGroups.count))") {
                    if pendingGroups.isEmpty {
                        Text("No pending group requests")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pendingGroups) { req in
                            HStack {
                                let userName = allProfiles.first(where: { $0.id == req.user_id }).map { $0.full_name.isEmpty ? $0.email : $0.full_name } ?? String(req.user_id.prefix(8))
                                let groupName = peerGroups.first(where: { $0.id == req.group_id })?.name ?? String(req.group_id.prefix(8))
                                VStack(alignment: .leading) {
                                    Text(userName)
                                        .font(.subheadline.bold())
                                    Text(groupName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Approve") {
                                    Task { await updateGroup(req.id, status: "approved") }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .font(.caption)

                                Button("Reject") {
                                    Task { await updateGroup(req.id, status: "rejected") }
                                }
                                .buttonStyle(.bordered)
                                .tint(.red)
                                .font(.caption)
                            }
                        }
                    }
                }

                Section("All Users (\(allProfiles.count))") {
                    ForEach(allProfiles) { user in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.full_name.isEmpty ? user.email : user.full_name)
                                    .font(.subheadline.bold())
                                Text("\(user.role.uppercased()) • \(user.status.uppercased())")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if user.role != "mentor" && user.role != "admin" {
                                Button("Make Mentor") {
                                    Task {
                                        await approveProfile(user, asMentor: true)
                                        await loadData()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .refreshable {
                await loadData()
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Admin Console")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Sign Out", role: .destructive) {
                        store.signOut()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await loadData() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await loadData()
            }
        }
    }

    private func loadData() async {
        isLoading = true
        defer { isLoading = false }
        do {
            pendingProfiles = try await supabase.fetchPendingProfiles().filter { $0.role != "admin" }
            allProfiles = try await supabase.fetchAllProfiles()
            peerGroups = try await supabase.fetchPeerGroups()
            pendingGroups = try await supabase.fetchPendingGroupMemberships()
        } catch {
            statusMessage = "Failed to load: \(error.localizedDescription)"
        }
    }

    private func approveProfile(_ profile: RemoteProfile, asMentor: Bool) async {
        do {
            try await supabase.updateProfile(
                id: profile.id,
                role: asMentor ? "mentor" : profile.role,
                status: "approved",
                eduVerified: asMentor ? true : nil
            )
            pendingProfiles.removeAll { $0.id == profile.id }
            statusMessage = "Approved \(profile.email)"
            await loadData()
            await store.loadFromSupabase()
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    private func rejectProfile(_ profile: RemoteProfile) async {
        do {
            try await supabase.updateProfile(id: profile.id, status: "rejected")
            pendingProfiles.removeAll { $0.id == profile.id }
            statusMessage = "Rejected \(profile.email)"
            await loadData()
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    private func updateGroup(_ id: String, status: String) async {
        do {
            try await supabase.updateGroupMembership(id: id, status: status)
            pendingGroups.removeAll { $0.id == id }
            statusMessage = "Group request \(status)"
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }
}
