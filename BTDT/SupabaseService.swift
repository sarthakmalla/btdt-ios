import Foundation
import AuthenticationServices
import UIKit

enum SupabaseConfig {
    static let url = ProcessInfo.processInfo.environment["SUPABASE_URL"] ?? "https://pfyswwiwbzbzkiuignxw.supabase.co"
    static let anonKey = ProcessInfo.processInfo.environment["SUPABASE_ANON_KEY"] ?? "sb_publishable_3-YLBVeMOMpOEe41S3XMQg_0WMfP8DJ"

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
    var degree: String?
    var year: String?
    var bio: String?
    var languages: [String]?
    var aura: Int?
    var is_online: Bool?
    var reply_minutes: Int?
    var edu_verified: Bool?
    var edu_email: String?
    var student_id_url: String?
}

struct RemoteChatThread: Codable, Identifiable {
    let id: String
    let student_id: String
    let mentor_id: String
    let created_at: String?
}

struct RemoteChatMessage: Codable, Identifiable {
    let id: String
    let thread_id: String
    let sender_id: String
    let text: String
    let image_url: String?
    let pdf_name: String?
    let pdf_url: String?
    let created_at: String?
}

struct RemoteBooking: Codable, Identifiable {
    let id: String
    let student_id: String
    let mentor_id: String
    let tier: String
    let price_eur: Int
    var status: String
    let notes: String?
    let created_at: String?
}

struct RemotePeerGroup: Codable, Identifiable {
    let id: String
    let name: String
    let university: String
    let home_country: String
}

struct RemoteKitTask: Codable, Identifiable {
    let id: String
    let user_id: String
    let phase: String
    let title: String
    let subtitle: String?
    let mentor_note: String?
    var is_done: Bool
    var decision: String
}

struct RemoteGroupMembership: Codable, Identifiable {
    let id: String
    let group_id: String
    let user_id: String
    var status: String     // "pending", "approved", "rejected"
}

final class WebAuthContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuthContextProvider()
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
    }
}

@MainActor
final class SupabaseService: ObservableObject {
    static let shared = SupabaseService()
    @Published var accessToken: String? {
        didSet { UserDefaults.standard.set(accessToken, forKey: "btdt_sb_access_token") }
    }
    @Published var refreshToken: String? {
        didSet { UserDefaults.standard.set(refreshToken, forKey: "btdt_sb_refresh_token") }
    }
    @Published var currentUserId: String? {
        didSet { UserDefaults.standard.set(currentUserId, forKey: "btdt_sb_user_id") }
    }
    @Published var currentRole: String = "student" {
        didSet { UserDefaults.standard.set(currentRole, forKey: "btdt_sb_role") }
    }

    private init() {
        self.accessToken = UserDefaults.standard.string(forKey: "btdt_sb_access_token")
        self.refreshToken = UserDefaults.standard.string(forKey: "btdt_sb_refresh_token")
        self.currentUserId = UserDefaults.standard.string(forKey: "btdt_sb_user_id")
        self.currentRole = UserDefaults.standard.string(forKey: "btdt_sb_role") ?? "student"
    }

    func refreshSessionIfNeeded() async {
        guard SupabaseConfig.isConfigured, let rt = refreshToken, !rt.isEmpty else { return }
        guard let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt]),
              let req = makeRequest(path: "/auth/v1/token?grant_type=refresh_token", method: "POST", body: body) else { return }
        if let (data, res) = try? await URLSession.shared.data(for: req),
           let http = res as? HTTPURLResponse, http.statusCode < 400,
           let auth = try? JSONDecoder().decode(AuthResponse.self, from: data) {
            if let token = auth.access_token { self.accessToken = token }
            if let newRt = auth.refresh_token { self.refreshToken = newRt }
            if let uid = auth.user?.id {
                self.currentUserId = uid
                if let pReq = makeRequest(path: "/rest/v1/profiles?id=eq.\(uid)&limit=1"),
                   let (pData, _) = try? await URLSession.shared.data(for: pReq),
                   let profile = (try? JSONDecoder().decode([RemoteProfile].self, from: pData))?.first {
                    self.currentRole = profile.role
                }
            }
        }
    }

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

    @discardableResult
    private func perform(_ req: URLRequest) async throws -> Data {
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let errObj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let msg = (errObj["error_description"] as? String)
                ?? (errObj["message"] as? String)
                ?? (errObj["msg"] as? String)
                ?? String(data: data, encoding: .utf8)
                ?? "Request failed (\(http.statusCode))"
            throw NSError(domain: "SupabaseAPI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return data
    }

    struct AuthResponse: Codable {
        let access_token: String?
        let refresh_token: String?
        let user: AuthUser?
        let msg: String?
        let error_description: String?
    }

    struct AuthUser: Codable {
        let id: String
        let email: String?
    }

    func signIn(email: String, password: String) async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=password", method: "POST", body: body) else { return nil }
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let errObj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let msg = (errObj["error_description"] as? String)
                ?? (errObj["msg"] as? String)
                ?? (errObj["message"] as? String)
                ?? String(data: data, encoding: .utf8)
                ?? "Sign in failed"
            throw NSError(domain: "SupabaseAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        self.accessToken = auth.access_token
        self.refreshToken = auth.refresh_token
        self.currentUserId = auth.user?.id
        if let uid = auth.user?.id,
           let profileReq = makeRequest(path: "/rest/v1/profiles?id=eq.\(uid)&limit=1") {
            if let (pData, _) = try? await URLSession.shared.data(for: profileReq),
               let profiles = try? JSONDecoder().decode([RemoteProfile].self, from: pData),
               let profile = profiles.first {
                self.currentRole = profile.role
                return profile
            } else {
                let fallbackName = email.split(separator: "@").first.map(String.init) ?? "Student"
                let insertPayload: [String: Any] = [
                    "id": uid,
                    "email": email,
                    "full_name": fallbackName,
                    "role": "student",
                    "status": "pending"
                ]
                if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
                   let iReq = makeRequest(path: "/rest/v1/profiles", method: "POST", body: iBody) {
                    _ = try? await perform(iReq)
                }
                self.currentRole = "student"
                return RemoteProfile(id: uid, email: email, full_name: fallbackName, role: "student", status: "pending")
            }
        }
        return nil
    }

    func signUp(email: String, password: String, fullName: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        guard let req = makeRequest(path: "/auth/v1/signup", method: "POST", body: body) else { return }
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let errObj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let msg = (errObj["error_description"] as? String)
                ?? (errObj["msg"] as? String)
                ?? (errObj["message"] as? String)
                ?? String(data: data, encoding: .utf8)
                ?? "Sign up failed"
            throw NSError(domain: "SupabaseAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        self.accessToken = auth.access_token
        self.refreshToken = auth.refresh_token
        self.currentUserId = auth.user?.id
        if let uid = auth.user?.id {
            let profilePayload: [String: Any] = [
                "id": uid,
                "email": email,
                "full_name": fullName,
                "role": "student",
                "status": "pending"
            ]
            let pBody = try JSONSerialization.data(withJSONObject: profilePayload)
            if let pReq = makeRequest(path: "/rest/v1/profiles", method: "POST", body: pBody) {
                _ = try await URLSession.shared.data(for: pReq)
            }
        }
    }

    func signInWithGoogle() async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let redirectURL = "btdt://auth-callback"
        let encodedRedirect = redirectURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? redirectURL
        guard let authURL = URL(string: "\(SupabaseConfig.url)/auth/v1/authorize?provider=google&redirect_to=\(encodedRedirect)") else {
            return nil
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "btdt") { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "No callback URL"]))
                }
            }
            session.presentationContextProvider = WebAuthContextProvider.shared
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }

        // Supabase returns access_token & refresh_token in URL fragment (#access_token=...)
        if let fragment = callbackURL.fragment {
            let params = Dictionary(uniqueKeysWithValues: fragment.split(separator: "&").compactMap { pair -> (String, String)? in
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                return (String(parts[0]), String(parts[1]))
            })
            if let token = params["access_token"] {
                self.accessToken = token
                if let rt = params["refresh_token"] { self.refreshToken = rt }
                if let userReq = makeRequest(path: "/auth/v1/user") {
                    let (uData, _) = try await URLSession.shared.data(for: userReq)
                    if let user = try? JSONDecoder().decode(AuthUser.self, from: uData) {
                        self.currentUserId = user.id
                        if let pReq = makeRequest(path: "/rest/v1/profiles?id=eq.\(user.id)&limit=1") {
                            let (pData, _) = try await URLSession.shared.data(for: pReq)
                            let profiles = try? JSONDecoder().decode([RemoteProfile].self, from: pData)
                            if let profile = profiles?.first {
                                self.currentRole = profile.role
                                return profile
                            } else {
                                let email = user.email ?? ""
                                let fallbackName = email.split(separator: "@").first.map(String.init) ?? "Student"
                                let insertPayload: [String: Any] = [
                                    "id": user.id,
                                    "email": email,
                                    "full_name": fallbackName,
                                    "role": "student",
                                    "status": "pending"
                                ]
                                if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
                                   let iReq = makeRequest(path: "/rest/v1/profiles", method: "POST", body: iBody) {
                                    _ = try? await perform(iReq)
                                }
                                return RemoteProfile(id: user.id, email: email, full_name: fallbackName, role: "student", status: "pending")
                            }
                        }
                    }
                }
            }
        }
        throw NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google sign-in did not return an access token."])
    }

    func signInWithApple(idToken: String, fullName: String, email: String) async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: [
            "provider": "apple",
            "id_token": idToken
        ])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=id_token", method: "POST", body: body) else { return nil }
        let data = try await perform(req)
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        self.accessToken = auth.access_token
        self.refreshToken = auth.refresh_token
        self.currentUserId = auth.user?.id
        if let uid = auth.user?.id {
            if let existing = try? await fetchMyProfile() {
                self.currentRole = existing.role
                return existing
            }
            let resolvedEmail = auth.user?.email ?? email
            let resolvedName = fullName.isEmpty ? (resolvedEmail.split(separator: "@").first.map(String.init) ?? "Student") : fullName
            let insertPayload: [String: Any] = [
                "id": uid,
                "email": resolvedEmail,
                "full_name": resolvedName,
                "role": "student",
                "status": "pending"
            ]
            if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
               let iReq = makeRequest(path: "/rest/v1/profiles", method: "POST", body: iBody) {
                _ = try? await perform(iReq)
            }
            return RemoteProfile(id: uid, email: resolvedEmail, full_name: resolvedName, role: "student", status: "pending")
        }
        return nil
    }

    func fetchMyProfile() async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId,
              let req = makeRequest(path: "/rest/v1/profiles?id=eq.\(uid)&limit=1") else {
            return nil
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteProfile].self, from: data))?.first
    }

    func fetchProfilesByIds(_ ids: [String]) async throws -> [String: RemoteProfile] {
        let unique = Array(Set(ids)).filter { !$0.isEmpty }
        guard SupabaseConfig.isConfigured, !unique.isEmpty else { return [:] }
        let list = unique.joined(separator: ",")
        guard let req = makeRequest(path: "/rest/v1/profiles?id=in.(\(list))") else { return [:] }
        let (data, _) = try await URLSession.shared.data(for: req)
        let listRes = (try? JSONDecoder().decode([RemoteProfile].self, from: data)) ?? []
        return Dictionary(uniqueKeysWithValues: listRes.map { ($0.id, $0) })
    }

    func fetchPendingProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/profiles?status=eq.pending&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data)
    }

    func fetchAllProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/profiles?order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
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
        try await perform(req)
    }

    func fetchPendingGroupMemberships() async throws -> [RemoteGroupMembership] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/group_memberships?status=eq.pending&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteGroupMembership].self, from: data)
    }

    func signOut() {
        accessToken = nil
        refreshToken = nil
        currentUserId = nil
        currentRole = "student"
    }

    func saveProfileDetails(
        role: String? = nil,
        homeCountry: String? = nil,
        targetCountry: String? = nil,
        targetUniversity: String? = nil,
        degree: String? = nil,
        year: String? = nil,
        bio: String? = nil,
        languages: [String]? = nil,
        isOnline: Bool? = nil,
        eduEmail: String? = nil
    ) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        var payload: [String: Any] = [:]
        if let role { payload["role"] = role }
        if let homeCountry { payload["home_country"] = homeCountry }
        if let targetCountry { payload["target_country"] = targetCountry }
        if let targetUniversity { payload["target_university"] = targetUniversity }
        if let degree { payload["degree"] = degree }
        if let year { payload["year"] = year }
        if let bio { payload["bio"] = bio }
        if let languages { payload["languages"] = languages }
        if let isOnline { payload["is_online"] = isOnline }
        if let eduEmail { payload["edu_email"] = eduEmail }
        guard !payload.isEmpty else { return }
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard let req = makeRequest(path: "/rest/v1/profiles?id=eq.\(uid)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func fetchApprovedMentors() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/profiles?role=eq.mentor&status=eq.approved&order=aura.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteProfile].self, from: data)) ?? []
    }

    func fetchChatThreads() async throws -> [RemoteChatThread] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId,
              let req = makeRequest(path: "/rest/v1/chat_threads?or=(student_id.eq.\(uid),mentor_id.eq.\(uid))&order=created_at.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteChatThread].self, from: data)) ?? []
    }

    func createOrGetThread(studentId: String? = nil, mentorId: String) async throws -> RemoteChatThread? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        let sId = studentId ?? uid
        if let checkReq = makeRequest(path: "/rest/v1/chat_threads?student_id=eq.\(sId)&mentor_id=eq.\(mentorId)&limit=1") {
            let (cData, _) = try await URLSession.shared.data(for: checkReq)
            if let existing = try? JSONDecoder().decode([RemoteChatThread].self, from: cData), let first = existing.first {
                return first
            }
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "student_id": sId,
            "mentor_id": mentorId
        ])
        guard var req = makeRequest(path: "/rest/v1/chat_threads", method: "POST", body: body) else { return nil }
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let data = try await perform(req)
        return (try? JSONDecoder().decode([RemoteChatThread].self, from: data))?.first
    }

    func fetchMessages(threadId: String) async throws -> [RemoteChatMessage] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/chat_messages?thread_id=eq.\(threadId)&order=created_at.asc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteChatMessage].self, from: data)) ?? []
    }

    func uploadChatAttachment(data: Data, filename: String, contentType: String) async throws -> String? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        let sanitized = filename.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "file"
        let safeName = "\(uid)/\(UUID().uuidString.lowercased())_\(sanitized)"
        let path = "/storage/v1/object/chat-attachments/\(safeName)"
        guard let url = URL(string: "\(SupabaseConfig.url)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken ?? SupabaseConfig.anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        let (_, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 { return nil }
        return "\(SupabaseConfig.url)/storage/v1/object/authenticated/chat-attachments/\(safeName)"
    }

    func signedChatAttachmentURL(from authenticatedUrl: String) async -> URL? {
        let marker = "/storage/v1/object/authenticated/"
        guard let range = authenticatedUrl.range(of: marker) else {
            return URL(string: authenticatedUrl)
        }
        let objectPath = String(authenticatedUrl[range.upperBound...])
        guard let body = try? JSONSerialization.data(withJSONObject: ["expiresIn": 3600]),
              let req = makeRequest(path: "/storage/v1/object/sign/\(objectPath)", method: "POST", body: body),
              let data = try? await perform(req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let signedPath = json["signedURL"] as? String else {
            return nil
        }
        return URL(string: "\(SupabaseConfig.url)/storage/v1\(signedPath)")
    }

    func sendChatMessage(threadId: String, text: String, imageUrl: String? = nil, pdfName: String? = nil, pdfUrl: String? = nil) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        var payload: [String: Any] = [
            "thread_id": threadId,
            "sender_id": uid,
            "text": text
        ]
        if let imageUrl { payload["image_url"] = imageUrl }
        if let pdfName { payload["pdf_name"] = pdfName }
        if let pdfUrl { payload["pdf_url"] = pdfUrl }
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard let req = makeRequest(path: "/rest/v1/chat_messages", method: "POST", body: body) else { return }
        try await perform(req)
    }

    func createBooking(mentorId: String, tier: String, priceEur: Int, notes: String) async throws -> RemoteBooking? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        let body = try JSONSerialization.data(withJSONObject: [
            "student_id": uid,
            "mentor_id": mentorId,
            "tier": tier,
            "price_eur": priceEur,
            "status": "pending",
            "notes": notes
        ])
        guard var req = makeRequest(path: "/rest/v1/bookings", method: "POST", body: body) else { return nil }
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let data = try await perform(req)
        return (try? JSONDecoder().decode([RemoteBooking].self, from: data))?.first
    }

    func fetchBookings() async throws -> [RemoteBooking] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId,
              let req = makeRequest(path: "/rest/v1/bookings?or=(student_id.eq.\(uid),mentor_id.eq.\(uid))&order=created_at.desc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteBooking].self, from: data)) ?? []
    }

    func updateBookingStatus(id: String, status: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["status": status])
        guard let req = makeRequest(path: "/rest/v1/bookings?id=eq.\(id)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func fetchPeerGroups() async throws -> [RemotePeerGroup] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/peer_groups?order=name.asc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemotePeerGroup].self, from: data)) ?? []
    }

    func fetchMyGroupMemberships() async throws -> [RemoteGroupMembership] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId,
              let req = makeRequest(path: "/rest/v1/group_memberships?user_id=eq.\(uid)") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteGroupMembership].self, from: data)) ?? []
    }

    func requestGroupJoin(groupId: String) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let body = try JSONSerialization.data(withJSONObject: [
            "group_id": groupId,
            "user_id": uid,
            "status": "pending"
        ])
        guard let req = makeRequest(path: "/rest/v1/group_memberships", method: "POST", body: body) else { return }
        try await perform(req)
    }

    func fetchKitTasks() async throws -> [RemoteKitTask] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId,
              let req = makeRequest(path: "/rest/v1/kit_tasks?user_id=eq.\(uid)&order=created_at.asc") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONDecoder().decode([RemoteKitTask].self, from: data)) ?? []
    }

    func upsertKitTask(id: String, phase: String, title: String, subtitle: String, mentorNote: String, isDone: Bool, targetUserId: String? = nil, mentorId: String? = nil) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        var payload: [String: Any] = [
            "id": id,
            "user_id": targetUserId ?? uid,
            "phase": phase,
            "title": title,
            "subtitle": subtitle,
            "mentor_note": mentorNote,
            "is_done": isDone
        ]
        if let mentorId { payload["mentor_id"] = mentorId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard var req = makeRequest(path: "/rest/v1/kit_tasks", method: "POST", body: body) else { return }
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        try await perform(req)
    }

    func toggleKitTask(id: String, isDone: Bool) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["is_done": isDone])
        guard let req = makeRequest(path: "/rest/v1/kit_tasks?id=eq.\(id)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func createKitTask(id: String, phase: String, title: String, subtitle: String, mentorNote: String) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let body = try JSONSerialization.data(withJSONObject: [
            "id": id,
            "user_id": uid,
            "phase": phase,
            "title": title,
            "subtitle": subtitle,
            "mentor_note": mentorNote,
            "is_done": false
        ])
        guard let req = makeRequest(path: "/rest/v1/kit_tasks", method: "POST", body: body) else { return }
        try await perform(req)
    }

    func uploadStudentID(imageData: Data) async throws -> String? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        let path = "/storage/v1/object/mentor-ids/\(uid).jpg"
        guard let url = URL(string: "\(SupabaseConfig.url)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken ?? SupabaseConfig.anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = imageData
        let (_, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "SupabaseStorage", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Failed to upload Student ID"])
        }
        let publicURL = "\(SupabaseConfig.url)/storage/v1/object/public/mentor-ids/\(uid).jpg"
        let body = try JSONSerialization.data(withJSONObject: ["student_id_url": publicURL])
        if let pReq = makeRequest(path: "/rest/v1/profiles?id=eq.\(uid)", method: "PATCH", body: body) {
            try await perform(pReq)
        }
        return publicURL
    }

    func updateGroupMembership(id: String, status: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["status": status])
        guard let req = makeRequest(path: "/rest/v1/group_memberships?id=eq.\(id)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func sendEduOTP(eduEmail: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["email": eduEmail, "create_user": false])
        guard let req = makeRequest(path: "/auth/v1/otp", method: "POST", body: body) else { return }
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "Failed to send OTP"
            throw NSError(domain: "SupabaseOTP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    func verifyEduOTP(eduEmail: String, code: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["email": eduEmail, "token": code, "type": "email"])
        guard let req = makeRequest(path: "/auth/v1/verify", method: "POST", body: body) else { return }
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "Invalid OTP"
            throw NSError(domain: "SupabaseOTP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if let uid = currentUserId {
            try await updateProfile(id: uid, eduVerified: true)
        }
    }
}
