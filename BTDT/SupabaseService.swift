import Foundation

enum SupabaseConfig {
    // Replace with your Supabase Project URL and anon key from Project Settings -> API
    static let url = ProcessInfo.processInfo.environment["SUPABASE_URL"] ?? "https://YOUR_PROJECT_ID.supabase.co"
    static let anonKey = ProcessInfo.processInfo.environment["SUPABASE_ANON_KEY"] ?? "YOUR_SUPABASE_ANON_KEY"

    static var isConfigured: Bool {
        !url.contains("YOUR_PROJECT_ID") && !anonKey.contains("YOUR_SUPABASE_ANON_KEY")
    }
}

struct RemoteProfile: Codable, Identifiable {
    let id: String
    let email: String
    var full_name: String
    var role: String       // "student", "mentor", "admin"
    var status: String     // "pending", "approved", "rejected"
    var home_country: String?
    var target_country: String?
    var target_university: String?
    var edu_verified: Bool?
}

struct RemoteGroupMembership: Codable, Identifiable {
    let id: String
    let group_id: String
    let user_id: String
    var status: String     // "pending", "approved", "rejected"
}

@MainActor
final class SupabaseService: ObservableObject {
    static let shared = SupabaseService()
    @Published var accessToken: String?
    @Published var currentUserId: String?
    @Published var currentRole: String = "student"

    private init() {}

    private func makeRequest(path: String, method: String = "GET", body: Data? = nil) -> URLRequest? {
        guard let url = URL(string: "\(SupabaseConfig.url)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken ?? SupabaseConfig.anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return req
    }

    func fetchPendingProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/profiles?status=eq.pending&order=created_at.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data)
    }

    func fetchAllProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/profiles?order=created_at.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data)
    }

    func updateProfile(id: String, role: String? = nil, status: String? = nil, eduVerified: Bool? = nil) async throws {
        guard SupabaseConfig.isConfigured else { return }
        var payload: [String: Any] = [:]
        if let role { payload["role"] = role }
        if let status { payload["status"] = status }
        if let eduVerified { payload["edu_verified"] = eduVerified }
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard let req = makeRequest(path: "/rest/v1/profiles?id=eq.\(id)", method: "PATCH", body: body) else { return }
        _ = try await URLSession.shared.data(for: req)
    }

    func fetchPendingGroupMemberships() async throws -> [RemoteGroupMembership] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/group_memberships?status=eq.pending&order=created_at.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode([RemoteGroupMembership].self, from: data)
    }

    func updateGroupMembership(id: String, status: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["status": status])
        guard let req = makeRequest(path: "/rest/v1/group_memberships?id=eq.\(id)", method: "PATCH", body: body) else { return }
        _ = try await URLSession.shared.data(for: req)
    }
}
