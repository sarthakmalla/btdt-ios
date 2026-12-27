import Foundation
import AuthenticationServices
import CryptoKit
import EventKit
import Security
import UIKit

enum SupabaseConfig {
    static let url = ProcessInfo.processInfo.environment["SUPABASE_URL"] ?? "https://pfyswwiwbzbzkiuignxw.supabase.co"
    // Publishable anon key is public by design; Postgres RLS is the security boundary.
    static let anonKey = ProcessInfo.processInfo.environment["SUPABASE_ANON_KEY"] ?? "sb_publishable_3-YLBVeMOMpOEe41S3XMQg_0WMfP8DJ"

    static var isConfigured: Bool {
        !url.contains("YOUR_PROJECT_ID") && !anonKey.contains("YOUR_SUPABASE_ANON_KEY")
    }
}

struct RemoteProfile: Codable, Identifiable {
    let id: String
    let email: String?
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
    var last_online_at: String?
    var reply_minutes: Int?
    var edu_verified: Bool?
    var id_verified_by_admin: Bool?
    var student_id_verified_version: String?
    var reviewed_by: String?
    var reviewed_at: String?
    var edu_email: String?
    var student_id_url: String?
    var avatar_url: String?
    var student_stage: String?
    var accept_async: Bool?
    var accept_calls: Bool?
    var accept_pickup: Bool?
    var available_days: [String]?
    var available_start: String?
    var available_end: String?
    var available_tz: String?
    var calendar_connected: Bool?
}

// Columns granted to authenticated on public.profiles (docs/supabase_schema.sql:1877-1905);
// excludes email, edu_email, student_id_url, which are served only via the private RPCs below.
let publicProfileSelect = "id,full_name,role,status,home_country,target_country,target_university,degree,year,bio,languages,aura,is_online,last_online_at,reply_minutes,edu_verified,avatar_url,student_stage,accept_async,accept_calls,accept_pickup,available_days,available_start,available_end,available_tz,calendar_connected,created_at"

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
    let scheduled_at: String?
    let slot_label: String?
    let notes: String?
    let created_at: String?
}

struct RemotePeerGroup: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let university: String
    let home_country: String
}

struct RemoteKitTask: Codable, Identifiable {
    let id: String
    let user_id: String
    var mentor_id: String?
    let phase: String
    let title: String
    let subtitle: String?
    let mentor_note: String?
    var is_done: Bool
}

struct RemoteGroupMembership: Codable, Identifiable, Equatable {
    let id: String
    let group_id: String
    let user_id: String
    var status: String     // "pending", "approved", "rejected"
}

struct RemotePeerGroupProfileSummary: Codable {
    let id: String
    let full_name: String
    let role: String?
    let home_country: String?
    let target_university: String?
}

struct RemotePeerGroupMember: Codable, Identifiable {
    let id: String
    let group_id: String
    let user_id: String
    let status: String
    let member: RemotePeerGroupProfileSummary?

    var displayName: String {
        let trimmed = member?.full_name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Campus Member" : trimmed
    }

    var roleLabel: String {
        (member?.role ?? "student").capitalized
    }
}

struct RemotePeerGroupMessageReport: Codable, Identifiable {
    let id: String
    let reporter_id: String
    let reason: String?
    let created_at: String?
}

struct RemotePeerGroupMessage: Codable, Identifiable {
    let id: String
    let group_id: String
    let sender_id: String
    let content: String
    let created_at: String?
    let sender: RemotePeerGroupProfileSummary?
    let reports: [RemotePeerGroupMessageReport]?

    var senderName: String {
        let trimmed = sender?.full_name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Campus Member" : trimmed
    }

    var reportCount: Int {
        reports?.count ?? 0
    }
}

enum ChatModerationError: LocalizedError {
    case blocked(code: String?, serverMessage: String)

    var errorDescription: String? {
        switch self {
        case .blocked(let code, let serverMessage):
            switch code {
            case "pii_contact":
                return String(localized: "chat.safe.send_blocked", defaultValue: "Blocked: Do not share phone numbers, emails, or external apps.")
            case "profanity":
                return String(localized: "chat.safe.profanity_send_blocked", defaultValue: "Blocked: Please keep chat respectful and avoid profanity.")
            case "unsafe_content":
                return String(localized: "chat.safe.unsafe_send_blocked", defaultValue: "Blocked: Content did not pass safety review.")
            case "moderation_unavailable":
                return String(localized: "chat.safe.moderation_unavailable", defaultValue: "Safety check is temporarily unavailable. Please try again.")
            default:
                let trimmed = serverMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty
                    ? String(localized: "chat.safe.send_blocked_generic", defaultValue: "Message blocked by safety filter.")
                    : trimmed
            }
        }
    }
}

struct RemoteReviewerSummary: Codable {
    let id: String
    let full_name: String
}

struct RemoteMentorReview: Codable, Identifiable {
    let id: String
    let booking_id: String
    let student_id: String
    let mentor_id: String
    let rating: Int
    let comment: String?
    let created_at: String?
    let student: RemoteReviewerSummary?

    var reviewerName: String {
        let trimmed = student?.full_name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Student" : trimmed
    }

    var trimmedComment: String {
        (comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct RemoteReviewedBookingRef: Codable {
    let booking_id: String
}

struct RemoteBusySlot: Codable {
    let start_at: String
    let end_at: String
}

enum CalendarSyncManager {
    enum SyncError: LocalizedError {
        case accessDenied

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                return "Apple Calendar access was denied. Enable Calendar permission in iOS Settings to sync busy times."
            }
        }
    }

    static func chunkIntervals(_ intervals: [DateInterval], maxDuration: TimeInterval = 11 * 3600 + 59 * 60) -> [DateInterval] {
        guard maxDuration > 0 else { return [] }
        var result: [DateInterval] = []
        result.reserveCapacity(intervals.count)
        for interval in intervals {
            guard interval.end > interval.start else { continue }
            var chunkStart = interval.start
            while chunkStart < interval.end {
                let chunkEnd = min(chunkStart.addingTimeInterval(maxDuration), interval.end)
                guard chunkEnd > chunkStart else { break }
                result.append(DateInterval(start: chunkStart, end: chunkEnd))
                chunkStart = chunkEnd
            }
        }
        return result
    }

    static func requestAccessAndFetchBusyIntervals(daysAhead: Int = 14) async throws -> [DateInterval] {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw SyncError.accessDenied }

        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: max(1, daysAhead), to: now) ?? now.addingTimeInterval(14 * 86_400)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let rawIntervals = store.events(matching: predicate)
            .filter { $0.availability != .free && $0.endDate > $0.startDate && $0.endDate > now }
            .map { DateInterval(start: max($0.startDate, now), end: min($0.endDate, end)) }
            .sorted { $0.start < $1.start }

        var merged: [DateInterval] = []
        for interval in rawIntervals {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return chunkIntervals(merged)
    }
}

final class WebAuthContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuthContextProvider()
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
    }
}

private enum TokenKeychain {
    private static let service = Bundle.main.bundleIdentifier ?? "com.btdt.app"

    static func read(key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    @discardableResult
    static func save(_ value: String?, key: String) -> OSStatus {
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
            let deleteStatus = SecItemDelete(baseQuery as CFDictionary)
            return (deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound) ? errSecSuccess : deleteStatus
        }
        let attrs: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData] = data
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil)
        }
        return updateStatus
    }
}

@MainActor
final class SupabaseService: ObservableObject {
    static let shared = SupabaseService()
    static let sessionInvalidatedNotification = Notification.Name("BTDTSessionInvalidated")
    private static let pendingKeychainWipeKey = "btdt_pending_keychain_wipe"
    private static let keychainSaveFailureDescription = String(
        localized: "auth.error.keychain_save_failed",
        defaultValue: "Could not securely save your session. Please sign in again."
    )
    private var refreshTask: Task<Bool, Never>?
    private var sessionGeneration: UInt64 = 0
    private var isHandlingKeychainFailure = false
    private var skipNextTokenKeychainSync = false

    @Published var keychainSaveFailureMessage: String? = nil

    var hasActiveSession: Bool {
        !(accessToken ?? "").isEmpty && !(currentUserId ?? "").isEmpty
    }
    @Published var accessToken: String? {
        didSet {
            guard !skipNextTokenKeychainSync else { return }
            let status = TokenKeychain.save(accessToken, key: "btdt_sb_access_token")
            if let value = accessToken, !value.isEmpty {
                if status != errSecSuccess {
                    handleKeychainSaveFailure(status: status, failedAccessToken: value)
                }
            } else if status != errSecSuccess {
                UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
            }
        }
    }
    @Published var refreshToken: String? {
        didSet {
            guard !skipNextTokenKeychainSync else { return }
            let status = TokenKeychain.save(refreshToken, key: "btdt_sb_refresh_token")
            if let value = refreshToken, !value.isEmpty {
                if status != errSecSuccess {
                    handleKeychainSaveFailure(status: status, failedRefreshToken: value)
                }
            } else if status != errSecSuccess {
                UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
            }
        }
    }
    @Published var currentUserId: String? {
        didSet { UserDefaults.standard.set(currentUserId, forKey: "btdt_sb_user_id") }
    }
    // Authoritative role is in-memory only (populated from verified server profile; never read from UserDefaults).
    @Published var currentRole: String = "student"

    // Isolated in-memory password recovery state (never written to Keychain or active session)
    @Published var showPasswordResetSheet: Bool = false
    @Published var recoveryAccessToken: String? = nil
    @Published var isExchangingRecoveryToken: Bool = false
    @Published var recoveryError: String? = nil
    @Published var passwordResetSuccessNotice: String? = nil

    // Isolated in-memory email confirmation callback state (never persisted until accepted)
    struct PendingEmailConfirmation {
        let accessToken: String
        let refreshToken: String?
        let user: AuthUser
    }

    enum EmailConfirmationOutcome {
        case verified(RemoteProfile)
        case needsAccountSwitch(PendingEmailConfirmation)
        case failed
        case ignored
    }

    @Published var showEmailConfirmationErrorSheet: Bool = false
    @Published var emailConfirmationError: String? = nil
    @Published var pendingEmailConfirmation: PendingEmailConfirmation? = nil

    private init() {
        // Complete any deferred Keychain wipe left over from an earlier locked-Keychain rollback failure
        let hadPendingWipe = UserDefaults.standard.bool(forKey: Self.pendingKeychainWipeKey)
        if hadPendingWipe {
            let wipeAccess = TokenKeychain.save(nil, key: "btdt_sb_access_token")
            let wipeRefresh = TokenKeychain.save(nil, key: "btdt_sb_refresh_token")
            if wipeAccess == errSecSuccess && wipeRefresh == errSecSuccess {
                UserDefaults.standard.removeObject(forKey: Self.pendingKeychainWipeKey)
            }
            if let oldUid = UserDefaults.standard.string(forKey: "btdt_sb_user_id"), !oldUid.isEmpty {
                UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks_\(oldUid)")
            }
            UserDefaults.standard.removeObject(forKey: "btdt_sb_user_id")
            UserDefaults.standard.removeObject(forKey: "btdt_sb_access_token")
            UserDefaults.standard.removeObject(forKey: "btdt_sb_refresh_token")
            UserDefaults.standard.removeObject(forKey: "btdt_sb_role")
            self.accessToken = nil
            self.refreshToken = nil
            self.currentUserId = nil
            self.currentRole = "student"
            return
        }

        // Migrate legacy plaintext tokens into iOS Keychain if present, then scrub UserDefaults
        var legacyMigrationFailed = false
        if let legacyAccess = UserDefaults.standard.string(forKey: "btdt_sb_access_token") {
            if TokenKeychain.read(key: "btdt_sb_access_token") == nil {
                if TokenKeychain.save(legacyAccess, key: "btdt_sb_access_token") != errSecSuccess {
                    legacyMigrationFailed = true
                }
            }
            UserDefaults.standard.removeObject(forKey: "btdt_sb_access_token")
        }
        if let legacyRefresh = UserDefaults.standard.string(forKey: "btdt_sb_refresh_token") {
            if TokenKeychain.read(key: "btdt_sb_refresh_token") == nil {
                if TokenKeychain.save(legacyRefresh, key: "btdt_sb_refresh_token") != errSecSuccess {
                    legacyMigrationFailed = true
                }
            }
            UserDefaults.standard.removeObject(forKey: "btdt_sb_refresh_token")
        }
        if legacyMigrationFailed {
            let wipeAccess = TokenKeychain.save(nil, key: "btdt_sb_access_token")
            let wipeRefresh = TokenKeychain.save(nil, key: "btdt_sb_refresh_token")
            if wipeAccess != errSecSuccess || wipeRefresh != errSecSuccess {
                UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
            }
            if let oldUid = UserDefaults.standard.string(forKey: "btdt_sb_user_id"), !oldUid.isEmpty {
                UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks_\(oldUid)")
            }
            UserDefaults.standard.removeObject(forKey: "btdt_sb_user_id")
            self.accessToken = nil
            self.refreshToken = nil
            self.currentUserId = nil
            self.keychainSaveFailureMessage = Self.keychainSaveFailureDescription
        } else {
            self.accessToken = TokenKeychain.read(key: "btdt_sb_access_token")
            self.refreshToken = TokenKeychain.read(key: "btdt_sb_refresh_token")
            self.currentUserId = UserDefaults.standard.string(forKey: "btdt_sb_user_id")
        }
        UserDefaults.standard.removeObject(forKey: "btdt_sb_role")
        self.currentRole = "student"
    }

    private func revokeUnpersistedTokensBestEffort(accessToken token: String?, refreshToken rt: String?) {
        guard SupabaseConfig.isConfigured else { return }
        let logoutRequest: URLRequest? = {
            guard let token, !token.isEmpty,
                  var req = makeRequest(path: "/auth/v1/logout?scope=global", method: "POST", useAuthHeader: false) else {
                return nil
            }
            req.timeoutInterval = 5
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return req
        }()
        let refreshRequest: URLRequest? = {
            guard let rt, !rt.isEmpty,
                  let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt]),
                  var req = makeRequest(path: "/auth/v1/token?grant_type=refresh_token", method: "POST", body: body, useAuthHeader: false) else {
                return nil
            }
            req.timeoutInterval = 5
            return req
        }()
        let retryLogoutTemplate = makeRequest(path: "/auth/v1/logout?scope=global", method: "POST", useAuthHeader: false)
        guard logoutRequest != nil || refreshRequest != nil else { return }
        Task {
            var needsRefresh = (logoutRequest == nil)
            if let req = logoutRequest,
               let (_, res) = try? await URLSession.shared.data(for: req),
               let http = res as? HTTPURLResponse,
               http.statusCode == 401 {
                needsRefresh = true
            }
            guard needsRefresh,
                  let rReq = refreshRequest,
                  let logoutTemplate = retryLogoutTemplate,
                  let (data, res) = try? await URLSession.shared.data(for: rReq),
                  let http = res as? HTTPURLResponse,
                  http.statusCode < 400,
                  let auth = try? JSONDecoder().decode(AuthResponse.self, from: data),
                  let freshAccess = auth.access_token, !freshAccess.isEmpty else {
                return
            }
            var req = logoutTemplate
            req.timeoutInterval = 5
            req.setValue("Bearer \(freshAccess)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    private func handleKeychainSaveFailure(
        status: OSStatus,
        failedAccessToken: String? = nil,
        failedRefreshToken: String? = nil
    ) {
        guard !isHandlingKeychainFailure else { return }
        isHandlingKeychainFailure = true
        defer { isHandlingKeychainFailure = false }
        let failedUid = currentUserId
        let previousAccessToken = accessToken
        let previousRefreshToken = refreshToken
        // Revoke existing session remotely (best-effort) and clear local state immediately
        signOut(revokeRemote: true)
        let unpersistedAccess = (failedAccessToken?.isEmpty == false && failedAccessToken != previousAccessToken) ? failedAccessToken : nil
        let unpersistedRefresh = (failedRefreshToken?.isEmpty == false && failedRefreshToken != previousRefreshToken) ? failedRefreshToken : nil
        revokeUnpersistedTokensBestEffort(accessToken: unpersistedAccess, refreshToken: unpersistedRefresh)
        keychainSaveFailureMessage = Self.keychainSaveFailureDescription
        var userInfo: [AnyHashable: Any] = [
            "reason": "keychain_save_failed",
            "osStatus": Int(status)
        ]
        if let failedUid {
            userInfo["uid"] = failedUid
        }
        NotificationCenter.default.post(name: Self.sessionInvalidatedNotification, object: nil, userInfo: userInfo)
    }

    /// Persists session tokens to Keychain before updating in-memory state.
    /// On any SecItemAdd/SecItemUpdate/stale-delete failure, rolls back/flags wipe, revokes tokens best-effort,
    /// notifies observers to re-login, and throws.
    private func persistSessionTokens(
        accessToken newAccessToken: String?,
        refreshToken newRefreshToken: String?,
        keepExistingRefreshIfNil: Bool = false,
        invalidateInFlightRefresh: Bool = true
    ) throws {
        if invalidateInFlightRefresh {
            sessionGeneration &+= 1
            refreshTask?.cancel()
            refreshTask = nil
        }
        let hasNewAccess = (newAccessToken?.isEmpty == false)
        if let newAccessToken, !newAccessToken.isEmpty {
            let status = TokenKeychain.save(newAccessToken, key: "btdt_sb_access_token")
            guard status == errSecSuccess else {
                handleKeychainSaveFailure(
                    status: status,
                    failedAccessToken: newAccessToken,
                    failedRefreshToken: newRefreshToken
                )
                throw NSError(
                    domain: "SupabaseKeychain",
                    code: Int(status),
                    userInfo: [NSLocalizedDescriptionKey: Self.keychainSaveFailureDescription]
                )
            }
        } else {
            let deleteStatus = TokenKeychain.save(nil, key: "btdt_sb_access_token")
            if deleteStatus != errSecSuccess {
                UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
            }
        }

        let resolvedRefreshToken: String?
        var refreshSlotReconciled = false
        if let newRefreshToken, !newRefreshToken.isEmpty {
            let status = TokenKeychain.save(newRefreshToken, key: "btdt_sb_refresh_token")
            guard status == errSecSuccess else {
                let rollbackStatus = TokenKeychain.save(nil, key: "btdt_sb_access_token")
                if rollbackStatus != errSecSuccess {
                    UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
                }
                handleKeychainSaveFailure(
                    status: status,
                    failedAccessToken: newAccessToken,
                    failedRefreshToken: newRefreshToken
                )
                throw NSError(
                    domain: "SupabaseKeychain",
                    code: Int(status),
                    userInfo: [NSLocalizedDescriptionKey: Self.keychainSaveFailureDescription]
                )
            }
            resolvedRefreshToken = newRefreshToken
            refreshSlotReconciled = true
        } else if keepExistingRefreshIfNil && hasNewAccess {
            resolvedRefreshToken = self.refreshToken
            refreshSlotReconciled = false
        } else {
            let deleteStatus = TokenKeychain.save(nil, key: "btdt_sb_refresh_token")
            if deleteStatus != errSecSuccess {
                UserDefaults.standard.set(true, forKey: Self.pendingKeychainWipeKey)
                if hasNewAccess {
                    _ = TokenKeychain.save(nil, key: "btdt_sb_access_token")
                    handleKeychainSaveFailure(
                        status: deleteStatus,
                        failedAccessToken: newAccessToken,
                        failedRefreshToken: nil
                    )
                    throw NSError(
                        domain: "SupabaseKeychain",
                        code: Int(deleteStatus),
                        userInfo: [NSLocalizedDescriptionKey: Self.keychainSaveFailureDescription]
                    )
                }
            } else {
                refreshSlotReconciled = true
            }
            resolvedRefreshToken = nil
        }

        skipNextTokenKeychainSync = true
        defer { skipNextTokenKeychainSync = false }
        self.accessToken = hasNewAccess ? newAccessToken : nil
        self.refreshToken = resolvedRefreshToken
        if hasNewAccess {
            if refreshSlotReconciled {
                UserDefaults.standard.removeObject(forKey: Self.pendingKeychainWipeKey)
            }
            self.keychainSaveFailureMessage = nil
        }
    }

    private static func jwtExpirationDate(_ jwt: String) -> Date? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder > 0 {
            payload.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let exp = json["exp"] as? TimeInterval {
            return Date(timeIntervalSince1970: exp)
        }
        if let expInt = json["exp"] as? Int {
            return Date(timeIntervalSince1970: TimeInterval(expInt))
        }
        return nil
    }

    @discardableResult
    func refreshSessionIfNeeded(force: Bool = false) async -> Bool {
        if !force,
           let token = accessToken, !token.isEmpty,
           let exp = Self.jwtExpirationDate(token),
           exp.timeIntervalSinceNow > 120 {
            return true
        }
        if let existing = refreshTask {
            return await existing.value
        }
        let startGeneration = sessionGeneration
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer {
                if self.sessionGeneration == startGeneration {
                    self.refreshTask = nil
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == startGeneration else { return false }
            guard SupabaseConfig.isConfigured, let rt = self.refreshToken, !rt.isEmpty else { return false }
            guard let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt]),
                  let req = self.makeRequest(path: "/auth/v1/token?grant_type=refresh_token", method: "POST", body: body, useAuthHeader: false) else {
                return false
            }
            guard let (data, res) = try? await URLSession.shared.data(for: req),
                  let http = res as? HTTPURLResponse else {
                return false
            }
            guard !Task.isCancelled, self.sessionGeneration == startGeneration else { return false }
            if http.statusCode == 400 || http.statusCode == 401 {
                let expiredUid = self.currentUserId
                self.signOut(revokeRemote: false)
                let userInfo: [AnyHashable: Any]? = expiredUid.map { ["uid": $0] }
                NotificationCenter.default.post(name: Self.sessionInvalidatedNotification, object: nil, userInfo: userInfo)
                return false
            }
            guard http.statusCode < 400,
                  let auth = try? JSONDecoder().decode(AuthResponse.self, from: data),
                  let token = auth.access_token, !token.isEmpty else {
                return false
            }
            do {
                try self.persistSessionTokens(
                    accessToken: token,
                    refreshToken: auth.refresh_token,
                    keepExistingRefreshIfNil: true,
                    invalidateInFlightRefresh: false
                )
            } catch {
                return false
            }
            if let uid = auth.user?.id {
                self.currentUserId = uid
                let encodedUid = Self.encodePostgRESTFilterValue(uid)
                if let pReq = self.makeRequest(path: "/rest/v1/profiles?select=\(publicProfileSelect)&id=eq.\(encodedUid)&limit=1"),
                   let pData = try? await self.perform(pReq, retryOnUnauthorized: false) {
                    guard !Task.isCancelled, self.sessionGeneration == startGeneration else { return false }
                    if let profile = (try? JSONDecoder().decode([RemoteProfile].self, from: pData))?.first {
                        self.currentRole = profile.role
                    }
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == startGeneration else { return false }
            return true
        }
        refreshTask = task
        return await task.value
    }

    // Client-side pre-send caps & PostgREST filter encoding are UX/hygiene guards only.
    // The server (Postgres CHECK constraints, triggers, RLS, and Edge Functions) is the sole security authority.
    enum ClientInputLimits {
        static let chatMessage = 4000
        static let peerGroupMessage = 2000
        static let bookingSlotLabel = 120
        static let bookingNotes = 1000
        static let profileBio = 1000
        static let kitTaskTitle = 200
        static let kitTaskNote = 2000
    }

    private nonisolated static let postgRESTFilterValueAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    nonisolated static func encodePostgRESTFilterValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: postgRESTFilterValueAllowed) ?? value
    }

    nonisolated static func validateMaxLength(_ value: String, max: Int, fieldName: String) throws {
        // Uses Unicode scalar count to align with Postgres char_length() while staying a client-only UX check.
        guard value.unicodeScalars.count <= max else {
            throw NSError(
                domain: "SupabaseInput",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "\(fieldName) must be at most \(max) characters."]
            )
        }
    }

    func makeRequest(path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json", useAuthHeader: Bool = true) -> URLRequest? {
        guard let url = URL(string: "\(SupabaseConfig.url)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        if useAuthHeader, let token = accessToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return req
    }

    @discardableResult
    private func perform(_ req: URLRequest, retryOnUnauthorized: Bool = true) async throws -> Data {
        let (data, res) = try await URLSession.shared.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode == 401, retryOnUnauthorized, refreshToken != nil {
            if await refreshSessionIfNeeded(force: true), let refreshed = accessToken, !refreshed.isEmpty {
                var retryReq = req
                retryReq.setValue("Bearer \(refreshed)", forHTTPHeaderField: "Authorization")
                return try await perform(retryReq, retryOnUnauthorized: false)
            }
        }
        if let http = res as? HTTPURLResponse, http.statusCode >= 400 {
            let errObj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let msg = (errObj["error_description"] as? String)
                ?? (errObj["message"] as? String)
                ?? (errObj["error"] as? String)
                ?? (errObj["msg"] as? String)
                ?? String(data: data, encoding: .utf8)
                ?? "Request failed (\(http.statusCode))"
            var info: [String: Any] = [NSLocalizedDescriptionKey: msg]
            if let pgCode = errObj["code"] as? String {
                info["pgCode"] = pgCode
            }
            if let authErrorCode = errObj["error_code"] as? String {
                info["authErrorCode"] = authErrorCode
            }
            throw NSError(domain: "SupabaseAPI", code: http.statusCode, userInfo: info)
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

    struct AuthUserMetadata: Codable {
        let full_name: String?
        let name: String?
    }

    struct AuthUser: Codable {
        let id: String
        let email: String?
        let user_metadata: AuthUserMetadata?
    }

    enum AuthErrorContext {
        case signIn
        case signUp
        case passwordResetRequest
        case passwordResetVerify
        case passwordResetComplete
        case resendConfirmation
        case oauthGoogle
        case oauthApple
    }

    static func userFacingAuthError(_ error: Error, context: AuthErrorContext) -> String {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            return "Unable to connect. Check your internet connection and try again."
        }
        if nsErr.domain == "SupabaseAuth" || nsErr.domain == "SupabaseRecovery" {
            return nsErr.localizedDescription
        }
        let code = nsErr.code
        let raw = nsErr.localizedDescription.lowercased()
        let errCode = ((nsErr.userInfo["authErrorCode"] as? String) ?? (nsErr.userInfo["pgCode"] as? String) ?? "").lowercased()

        if code == 429 || errCode.contains("rate_limit") || raw.contains("rate limit") || raw.contains("too many requests") {
            return "Too many attempts. Please wait a moment and try again."
        }

        switch context {
        case .signIn:
            if errCode == "email_not_confirmed" || raw.contains("email not confirmed") {
                return "Please verify your email address before signing in."
            }
            if code == 400 || code == 401 || code == 422 || errCode == "invalid_credentials" || raw.contains("invalid login") || raw.contains("invalid_grant") {
                return "Invalid email or password."
            }
            return "Sign-in failed. Please try again."

        case .signUp:
            if errCode == "weak_password" || raw.contains("weak_password") || (raw.contains("password") && (raw.contains("short") || raw.contains("weak") || raw.contains("character") || raw.contains("leaked") || raw.contains("pwned") || raw.contains("breach"))) {
                return "Password does not meet security requirements. Choose a stronger password."
            }
            if errCode == "user_already_exists" || raw.contains("already registered") || raw.contains("already exists") {
                return "Unable to complete sign-up. If you already have an account, try signing in or resetting your password."
            }
            return "Unable to create account right now. Please try again."

        case .passwordResetRequest:
            return "Unable to process your request right now. Please try again."

        case .passwordResetVerify:
            if code == 400 || code == 401 || code == 403 || code == 422 {
                return "This reset code is invalid or expired. Check the code or request a new one."
            }
            return "Could not verify reset code. Please try again."

        case .passwordResetComplete:
            if code == 401 || code == 403 {
                return "Your reset session expired before saving. Request a new code."
            }
            if code == 422 || errCode == "weak_password" || errCode == "same_password" || raw.contains("password") {
                return "Password does not meet security requirements or matches your current password. Choose a different, stronger password."
            }
            return "Could not update password. Please try again."

        case .resendConfirmation:
            return "Unable to process your request right now. Please try again."

        case .oauthGoogle:
            return "Google sign-in could not be completed. Please try again."

        case .oauthApple:
            return "Apple sign-in could not be completed. Please try again."
        }
    }

    private func mappedAuthError(_ error: Error, context: AuthErrorContext, domain: String = "SupabaseAuth") -> NSError {
        let nsErr = error as NSError
        let msg = Self.userFacingAuthError(error, context: context)
        return NSError(domain: domain, code: nsErr.code, userInfo: [NSLocalizedDescriptionKey: msg])
    }

    func signIn(email: String, password: String) async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=password", method: "POST", body: body, useAuthHeader: false) else { return nil }
        let auth: AuthResponse
        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .signIn)
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)
        self.currentUserId = auth.user?.id
        if let uid = auth.user?.id {
            let existing: RemoteProfile?
            do {
                existing = try await fetchMyProfile()
            } catch {
                throw mappedAuthError(error, context: .signIn)
            }
            if let existing {
                self.currentRole = existing.role
                return existing
            }
            let metaName = auth.user?.user_metadata?.full_name ?? auth.user?.user_metadata?.name
            let emailFallback = email.split(separator: "@").first.map(String.init) ?? "Student"
            let fallbackName = (metaName?.isEmpty == false ? metaName : nil) ?? emailFallback
            let insertPayload: [String: Any] = [
                "id": uid,
                "email": email,
                "full_name": fallbackName,
                "role": "student",
                "status": "approved"
            ]
            if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
               var iReq = makeRequest(path: "/rest/v1/profiles?on_conflict=id", method: "POST", body: iBody) {
                iReq.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
                do {
                    _ = try await perform(iReq)
                } catch {
                    if Self.isAccountDeletionInProgressError(error) {
                        throw AccountDeletionError.deletionInProgress
                    }
                    throw error
                }
            }
            guard let created = try await fetchMyProfile() else {
                throw Self.profileLoadError()
            }
            self.currentRole = created.role
            return created
        }
        return nil
    }

    func signUp(email: String, password: String, fullName: String, homeCountry: String = "") async throws {
        guard SupabaseConfig.isConfigured else { return }
        var userData: [String: Any] = ["full_name": fullName]
        if !homeCountry.isEmpty { userData["home_country"] = homeCountry }
        let body = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password,
            "data": userData
        ])
        let encodedRedirect = "https%3A%2F%2Fbtdt.study%2Fauth-callback"
        guard let req = makeRequest(path: "/auth/v1/signup?redirect_to=\(encodedRedirect)", method: "POST", body: body, useAuthHeader: false) else { return }
        let auth: AuthResponse
        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .signUp)
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)
        self.currentUserId = auth.user?.id
        // Only write profile via REST if an authenticated session token was issued (autoconfirm on);
        // when email confirmation is required, handle_new_user() creates the profile server-side.
        if let uid = auth.user?.id, let token = auth.access_token, !token.isEmpty {
            var profilePayload: [String: Any] = [
                "id": uid,
                "email": email,
                "full_name": fullName,
                "role": "student",
                "status": "approved"
            ]
            if !homeCountry.isEmpty { profilePayload["home_country"] = homeCountry }
            let pBody = try JSONSerialization.data(withJSONObject: profilePayload)
            if var pReq = makeRequest(path: "/rest/v1/profiles?on_conflict=id", method: "POST", body: pBody) {
                pReq.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
                do {
                    try await perform(pReq)
                } catch {
                    throw mappedAuthError(error, context: .signUp)
                }
            }
        }
    }

    func resetPassword(email: String) async throws {
        recoveryAccessToken = nil
        recoveryError = nil
        guard SupabaseConfig.isConfigured else { return }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let body = try JSONSerialization.data(withJSONObject: ["email": clean])
        guard let req = makeRequest(path: "/functions/v1/send-recovery-otp", method: "POST", body: body, useAuthHeader: false) else { return }
        do {
            try await perform(req, retryOnUnauthorized: false)
        } catch {
            throw mappedAuthError(error, context: .passwordResetRequest)
        }
    }

    func verifyPasswordResetOTP(email: String, code: String) async throws {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanCode = code.filter(\.isNumber)
        guard cleanCode.count == 6 else {
            let msg = "Enter the 6-digit code from your email."
            recoveryError = msg
            throw NSError(domain: "SupabaseRecovery", code: 400, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        recoveryAccessToken = nil
        recoveryError = nil
        passwordResetSuccessNotice = nil

        guard SupabaseConfig.isConfigured else {
            recoveryAccessToken = "offline-recovery-token"
            return
        }

        isExchangingRecoveryToken = true
        defer { isExchangingRecoveryToken = false }

        let body = try JSONSerialization.data(withJSONObject: [
            "email": cleanEmail,
            "code": cleanCode
        ])
        guard let req = makeRequest(path: "/functions/v1/verify-recovery-otp", method: "POST", body: body, useAuthHeader: false) else {
            let msg = "Could not verify reset code."
            recoveryError = msg
            throw NSError(domain: "SupabaseRecovery", code: 400, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
            if let token = auth.access_token, !token.isEmpty {
                recoveryAccessToken = token
                recoveryError = nil
            } else {
                let msg = "This reset code is invalid or expired. Request a new code."
                recoveryError = msg
                throw NSError(domain: "SupabaseRecovery", code: 401, userInfo: [NSLocalizedDescriptionKey: msg])
            }
        } catch let err as NSError {
            recoveryAccessToken = nil
            if err.domain == "SupabaseRecovery" {
                throw err
            }
            let msg = Self.userFacingAuthError(err, context: .passwordResetVerify)
            recoveryError = msg
            throw NSError(domain: "SupabaseRecovery", code: err.code, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    func resendConfirmationEmail(email: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let encodedRedirect = "https%3A%2F%2Fbtdt.study%2Fauth-callback"
        let body = try JSONSerialization.data(withJSONObject: [
            "type": "signup",
            "email": clean
        ])
        guard let req = makeRequest(path: "/auth/v1/resend?redirect_to=\(encodedRedirect)", method: "POST", body: body, useAuthHeader: false) else { return }
        do {
            try await perform(req, retryOnUnauthorized: false)
        } catch {
            throw mappedAuthError(error, context: .resendConfirmation)
        }
    }

    nonisolated static func isPasswordRecoveryURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "btdt" else { return false }
        if url.host?.lowercased() == "reset-password" { return true }
        return url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "reset-password"
    }

    nonisolated static func isAuthCallbackURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "btdt" else { return false }
        if url.host?.lowercased() == "auth-callback" { return true }
        return url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "auth-callback"
    }

    private struct ParsedAuthCallback {
        let accessToken: String?
        let refreshToken: String?
        let tokenHash: String?
        let type: String?
        let code: String?
        let error: String?
        let errorCode: String?
        let errorDescription: String?
    }

    private func parseAuthCallback(_ url: URL) -> ParsedAuthCallback {
        let queryParams = parseCallbackParams(url.query)
        let fragmentParams = parseCallbackParams(url.fragment)
        return ParsedAuthCallback(
            accessToken: fragmentParams["access_token"],
            refreshToken: fragmentParams["refresh_token"],
            tokenHash: queryParams["token_hash"] ?? fragmentParams["token_hash"],
            type: (fragmentParams["type"] ?? queryParams["type"])?.lowercased(),
            code: queryParams["code"] ?? fragmentParams["code"],
            error: (fragmentParams["error"] ?? queryParams["error"])?.lowercased(),
            errorCode: (fragmentParams["error_code"] ?? queryParams["error_code"])?.lowercased(),
            errorDescription: fragmentParams["error_description"] ?? queryParams["error_description"]
        )
    }

    func dismissPasswordReset() {
        showPasswordResetSheet = false
        recoveryAccessToken = nil
        recoveryError = nil
        isExchangingRecoveryToken = false
    }

    func dismissEmailConfirmationError() {
        showEmailConfirmationErrorSheet = false
        emailConfirmationError = nil
    }

    func cancelPendingEmailConfirmation() {
        pendingEmailConfirmation = nil
    }

    func handleAuthCallbackURL(_ url: URL) async -> EmailConfirmationOutcome {
        guard Self.isAuthCallbackURL(url) else { return .ignored }
        emailConfirmationError = nil
        showEmailConfirmationErrorSheet = false

        let parsed = parseAuthCallback(url)

        if parsed.errorCode == "otp_expired" || parsed.error == "access_denied" {
            emailConfirmationError = "This confirmation link has expired or was already used. Request a new confirmation email below."
            showEmailConfirmationErrorSheet = true
            return .failed
        }
        if let errMsg = parsed.errorDescription ?? parsed.error, !errMsg.isEmpty {
            emailConfirmationError = errMsg
            showEmailConfirmationErrorSheet = true
            return .failed
        }

        // Ignore pure PKCE OAuth callbacks (handled by ASWebAuthenticationSession)
        if parsed.code != nil && parsed.type == nil && parsed.accessToken == nil {
            return .ignored
        }

        guard let token = parsed.accessToken, !token.isEmpty else {
            emailConfirmationError = "Invalid or incomplete confirmation link. Request a new confirmation email below."
            showEmailConfirmationErrorSheet = true
            return .failed
        }

        guard parsed.type == "signup" else {
            emailConfirmationError = "This link is not a valid email confirmation link."
            showEmailConfirmationErrorSheet = true
            return .failed
        }

        guard SupabaseConfig.isConfigured else {
            emailConfirmationError = "Backend service is not configured. Please try again later."
            showEmailConfirmationErrorSheet = true
            return .failed
        }

        // Verify token and identify user without mutating the current session yet
        guard var userReq = makeRequest(path: "/auth/v1/user", useAuthHeader: false) else {
            emailConfirmationError = "Could not verify your email confirmation link. Please try again."
            showEmailConfirmationErrorSheet = true
            return .failed
        }
        userReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let user: AuthUser
        do {
            let uData = try await perform(userReq, retryOnUnauthorized: false)
            user = try JSONDecoder().decode(AuthUser.self, from: uData)
        } catch {
            emailConfirmationError = "This confirmation link has expired or could not be verified. Request a new confirmation email below."
            showEmailConfirmationErrorSheet = true
            return .failed
        }

        if hasActiveSession, let existingUid = currentUserId, existingUid != user.id {
            let pending = PendingEmailConfirmation(
                accessToken: token,
                refreshToken: parsed.refreshToken,
                user: user
            )
            pendingEmailConfirmation = pending
            return .needsAccountSwitch(pending)
        }

        do {
            let profile = try await applyConfirmedSession(
                accessToken: token,
                refreshToken: parsed.refreshToken,
                user: user
            )
            return .verified(profile)
        } catch {
            if (error as NSError).domain != "SupabaseKeychain" {
                emailConfirmationError = "Your email was confirmed, but we couldn't load your profile. Try signing in."
                showEmailConfirmationErrorSheet = true
            }
            return .failed
        }
    }

    func completePendingEmailConfirmation(_ pending: PendingEmailConfirmation) async -> RemoteProfile? {
        pendingEmailConfirmation = nil
        do {
            return try await applyConfirmedSession(
                accessToken: pending.accessToken,
                refreshToken: pending.refreshToken,
                user: pending.user
            )
        } catch {
            if (error as NSError).domain != "SupabaseKeychain" {
                emailConfirmationError = "Your email was confirmed, but we couldn't load your profile. Try signing in."
                showEmailConfirmationErrorSheet = true
            }
            return nil
        }
    }

    private func applyConfirmedSession(accessToken: String, refreshToken: String?, user: AuthUser) async throws -> RemoteProfile {
        // Only preserve an existing refreshToken if confirming the exact same currently-active user.
        let isSameActiveUser = hasActiveSession && currentUserId == user.id
        try persistSessionTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            keepExistingRefreshIfNil: isSameActiveUser
        )
        self.currentUserId = user.id

        if let existing = try await fetchMyProfile() {
            self.currentRole = existing.role
            return existing
        }

        let email = user.email ?? ""
        let metaName = user.user_metadata?.full_name ?? user.user_metadata?.name ?? ""
        let emailPrefix = email.split(separator: "@").first.map(String.init) ?? "Student"
        let resolvedName = metaName.isEmpty ? emailPrefix : metaName
        let insertPayload: [String: Any] = [
            "id": user.id,
            "email": email,
            "full_name": resolvedName,
            "role": "student",
            "status": "approved"
        ]
        if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
           var iReq = makeRequest(path: "/rest/v1/profiles?on_conflict=id", method: "POST", body: iBody) {
            iReq.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            do {
                _ = try await perform(iReq)
            } catch {
                if Self.isAccountDeletionInProgressError(error) {
                    throw AccountDeletionError.deletionInProgress
                }
                throw error
            }
        }
        guard let created = try await fetchMyProfile() else {
            throw Self.profileLoadError()
        }
        self.currentRole = created.role
        return created
    }

    func handlePasswordRecoveryURL(_ url: URL) async {
        guard Self.isPasswordRecoveryURL(url) else { return }
        recoveryAccessToken = nil
        recoveryError = nil
        isExchangingRecoveryToken = false
        passwordResetSuccessNotice = nil
        showPasswordResetSheet = true

        let parsed = parseAuthCallback(url)

        if parsed.errorCode == "otp_expired" || parsed.error == "access_denied" {
            recoveryError = "This password reset link has expired or was already used. Request a new link below."
            return
        }
        if let errMsg = parsed.errorDescription ?? parsed.error, !errMsg.isEmpty {
            recoveryError = errMsg
            return
        }

        // Reject raw bearer tokens via custom URL scheme; require scanner-safe token_hash verified via /auth/v1/verify
        if let tokenHash = parsed.tokenHash, !tokenHash.isEmpty {
            guard parsed.type == "recovery" else {
                recoveryError = "This link is not a valid password reset link."
                return
            }
            guard SupabaseConfig.isConfigured else {
                recoveryAccessToken = "offline-recovery-token"
                return
            }
            isExchangingRecoveryToken = true
            defer { isExchangingRecoveryToken = false }
            do {
                let body = try JSONSerialization.data(withJSONObject: [
                    "token_hash": tokenHash,
                    "type": "recovery"
                ])
                guard let req = makeRequest(path: "/auth/v1/verify", method: "POST", body: body, useAuthHeader: false) else {
                    recoveryError = "Could not verify password reset link."
                    return
                }
                let data = try await perform(req, retryOnUnauthorized: false)
                let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
                if let token = auth.access_token, !token.isEmpty {
                    recoveryAccessToken = token
                } else {
                    recoveryError = "This password reset link has expired or was already used. Request a new link below."
                }
            } catch {
                recoveryError = "This password reset link has expired or was already used. Request a new link below."
            }
            return
        }

        recoveryError = "Invalid or incomplete password reset link. Request a new link below."
    }

    func completePasswordReset(newPassword: String) async throws {
        guard let recoveryToken = recoveryAccessToken, !recoveryToken.isEmpty else {
            let msg = "Your reset session expired. Please request a new reset code."
            recoveryError = msg
            throw NSError(domain: "SupabaseRecovery", code: 401, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        guard SupabaseConfig.isConfigured else {
            dismissPasswordReset()
            passwordResetSuccessNotice = "Password updated. Log in with your new password."
            return
        }
        let body = try JSONSerialization.data(withJSONObject: ["password": newPassword])
        guard var req = makeRequest(path: "/auth/v1/user", method: "PUT", body: body, useAuthHeader: false) else { return }
        req.setValue("Bearer \(recoveryToken)", forHTTPHeaderField: "Authorization")
        do {
            try await perform(req, retryOnUnauthorized: false)
        } catch let err as NSError {
            let mapped = mappedAuthError(err, context: .passwordResetComplete, domain: "SupabaseRecovery")
            if err.code == 401 || err.code == 403 {
                recoveryAccessToken = nil
                recoveryError = mapped.localizedDescription
            }
            throw mapped
        }
        if var logoutReq = makeRequest(path: "/auth/v1/logout?scope=global", method: "POST", useAuthHeader: false) {
            logoutReq.setValue("Bearer \(recoveryToken)", forHTTPHeaderField: "Authorization")
            _ = try? await perform(logoutReq, retryOnUnauthorized: false)
        }
        recoveryAccessToken = nil
        recoveryError = nil
        showPasswordResetSheet = false
        passwordResetSuccessNotice = "Password updated. Log in with your new password."
    }

    private func makePKCEPair() -> (verifier: String, challenge: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let hash = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return (verifier, challenge)
    }

    private func parseCallbackParams(_ raw: String?) -> [String: String] {
        guard let raw, !raw.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let k = String(parts[0])
            let v = String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(parts[1])
            out[k] = v
        }
        return out
    }

    func signInWithGoogle() async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let redirectURL = "btdt://auth-callback"
        let encodedRedirect = redirectURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? redirectURL
        let pkce = makePKCEPair()
        guard let authURL = URL(string: "\(SupabaseConfig.url)/auth/v1/authorize?provider=google&redirect_to=\(encodedRedirect)&code_challenge=\(pkce.challenge)&code_challenge_method=s256") else {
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

        guard Self.isAuthCallbackURL(callbackURL) else {
            throw NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google sign-in could not be completed. Please try again."])
        }
        let queryParams = parseCallbackParams(callbackURL.query)
        let fragmentParams = parseCallbackParams(callbackURL.fragment)
        if queryParams["error_description"] != nil || fragmentParams["error_description"] != nil || queryParams["error"] != nil || fragmentParams["error"] != nil {
            throw NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google sign-in could not be completed. Please try again."])
        }

        guard let code = queryParams["code"], !code.isEmpty else {
            throw NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google sign-in could not be completed. Please try again."])
        }
        let body = try JSONSerialization.data(withJSONObject: ["auth_code": code, "code_verifier": pkce.verifier])
        guard let exchReq = makeRequest(path: "/auth/v1/token?grant_type=pkce", method: "POST", body: body, useAuthHeader: false) else { return nil }
        let auth: AuthResponse
        do {
            let data = try await perform(exchReq, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .oauthGoogle)
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)

        guard let userReq = makeRequest(path: "/auth/v1/user") else {
            signOut(revokeRemote: false)
            throw NSError(domain: "SupabaseAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "Google sign-in could not be completed. Please try again."])
        }
        let user: AuthUser
        do {
            let uData = try await perform(userReq)
            user = try JSONDecoder().decode(AuthUser.self, from: uData)
        } catch {
            signOut(revokeRemote: false)
            throw mappedAuthError(error, context: .oauthGoogle)
        }
        self.currentUserId = user.id
        let email = user.email ?? ""
        let metaName = user.user_metadata?.full_name ?? user.user_metadata?.name ?? ""
        let emailPrefix = email.split(separator: "@").first.map(String.init) ?? "Student"
        let resolvedName = metaName.isEmpty ? emailPrefix : metaName

        if var existing = try await fetchMyProfile() {
            if (existing.full_name.isEmpty || existing.full_name == emailPrefix), !metaName.isEmpty {
                try? await saveProfileDetails(fullName: metaName)
                existing.full_name = metaName
            }
            self.currentRole = existing.role
            return existing
        }

        let insertPayload: [String: Any] = [
            "id": user.id,
            "email": email,
            "full_name": resolvedName,
            "role": "student",
            "status": "approved"
        ]
        if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
           var iReq = makeRequest(path: "/rest/v1/profiles?on_conflict=id", method: "POST", body: iBody) {
            iReq.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            do {
                _ = try await perform(iReq)
            } catch {
                if Self.isAccountDeletionInProgressError(error) {
                    throw AccountDeletionError.deletionInProgress
                }
                throw error
            }
        }
        guard let created = try await fetchMyProfile() else {
            throw Self.profileLoadError()
        }
        self.currentRole = created.role
        return created
    }

    func signInWithApple(idToken: String, fullName: String, email: String) async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: [
            "provider": "apple",
            "id_token": idToken
        ])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=id_token", method: "POST", body: body, useAuthHeader: false) else { return nil }
        let auth: AuthResponse
        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .oauthApple)
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)
        self.currentUserId = auth.user?.id
        if let uid = auth.user?.id {
            let resolvedEmail = auth.user?.email ?? email
            let emailPrefix = resolvedEmail.split(separator: "@").first.map(String.init) ?? "Student"
            let cleanAppleName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
            if var existing = try await fetchMyProfile() {
                if !cleanAppleName.isEmpty && (existing.full_name.isEmpty || existing.full_name == emailPrefix) {
                    try? await saveProfileDetails(fullName: cleanAppleName)
                    existing.full_name = cleanAppleName
                }
                self.currentRole = existing.role
                return existing
            }
            let resolvedName = cleanAppleName.isEmpty ? emailPrefix : cleanAppleName
            let insertPayload: [String: Any] = [
                "id": uid,
                "email": resolvedEmail,
                "full_name": resolvedName,
                "role": "student",
                "status": "approved"
            ]
            if let iBody = try? JSONSerialization.data(withJSONObject: insertPayload),
               var iReq = makeRequest(path: "/rest/v1/profiles?on_conflict=id", method: "POST", body: iBody) {
                iReq.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
                do {
                    _ = try await perform(iReq)
                } catch {
                    if Self.isAccountDeletionInProgressError(error) {
                        throw AccountDeletionError.deletionInProgress
                    }
                    throw error
                }
            }
            guard let created = try await fetchMyProfile() else {
                throw Self.profileLoadError()
            }
            self.currentRole = created.role
            return created
        }
        return nil
    }

    private static func profileLoadError() -> NSError {
        NSError(
            domain: "SupabaseProfile",
            code: 500,
            userInfo: [NSLocalizedDescriptionKey: "Could not load your profile. Please check your connection and try again."]
        )
    }

    func fetchMyProfile() async throws -> RemoteProfile? {
        guard SupabaseConfig.isConfigured, currentUserId != nil,
              let req = makeRequest(path: "/rest/v1/rpc/get_my_private_profile", method: "POST", body: Data("{}".utf8)) else {
            return nil
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data).first
    }

    func fetchProfilesByIds(_ ids: [String]) async throws -> [String: RemoteProfile] {
        let unique = Array(Set(ids)).filter { !$0.isEmpty && UUID(uuidString: $0) != nil }
        guard SupabaseConfig.isConfigured, !unique.isEmpty else { return [:] }
        var map: [String: RemoteProfile] = [:]
        for start in stride(from: 0, to: unique.count, by: 40) {
            let chunk = unique[start..<min(start + 40, unique.count)]
                .map(Self.encodePostgRESTFilterValue)
                .joined(separator: ",")
            guard let req = makeRequest(path: "/rest/v1/profiles?select=\(publicProfileSelect)&id=in.(\(chunk))") else { continue }
            let data = try await perform(req)
            let listRes = try JSONDecoder().decode([RemoteProfile].self, from: data)
            for item in listRes { map[item.id] = item }
        }
        return map
    }

    func fetchPendingProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured else { return [] }
        return try await fetchAllProfiles().filter { $0.status == "pending" }
    }

    func fetchAllProfiles() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/rpc/admin_list_profiles", method: "POST", body: Data("{}".utf8)) else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data)
    }

    func fetchMentorIDVersion(profileId: String) async throws -> String? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: ["p_profile_id": profileId])
        guard let req = makeRequest(path: "/rest/v1/rpc/admin_get_mentor_id_version", method: "POST", body: body) else {
            return nil
        }
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(String?.self, from: data)
        let trimmed = decoded?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    func updateProfile(
        id: String,
        role: String? = nil,
        status: String? = nil,
        eduVerified: Bool? = nil,
        idVerifiedByAdmin: Bool? = nil,
        studentIdVerifiedVersion: String? = nil
    ) async throws {
        guard SupabaseConfig.isConfigured else { return }
        var payload: [String: Any] = [:]
        if let role { payload["role"] = role }
        if let status { payload["status"] = status }
        if let eduVerified { payload["edu_verified"] = eduVerified }
        if let idVerifiedByAdmin { payload["id_verified_by_admin"] = idVerifiedByAdmin }
        if let studentIdVerifiedVersion { payload["student_id_verified_version"] = studentIdVerifiedVersion }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let encodedId = Self.encodePostgRESTFilterValue(id)
        guard let req = makeRequest(path: "/rest/v1/profiles?id=eq.\(encodedId)", method: "PATCH", body: body) else { return }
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

    func signOut(revokeRemote: Bool = true) {
        let tokenToRevoke = accessToken
        let refreshToRevoke = refreshToken
        let logoutRequest: URLRequest? = {
            guard revokeRemote,
                  SupabaseConfig.isConfigured,
                  let token = tokenToRevoke, !token.isEmpty,
                  var req = makeRequest(path: "/auth/v1/logout?scope=global", method: "POST", useAuthHeader: false) else {
                return nil
            }
            req.timeoutInterval = 5
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return req
        }()
        let refreshRequest: URLRequest? = {
            guard revokeRemote,
                  SupabaseConfig.isConfigured,
                  let rt = refreshToRevoke, !rt.isEmpty,
                  let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt]),
                  var req = makeRequest(path: "/auth/v1/token?grant_type=refresh_token", method: "POST", body: body, useAuthHeader: false) else {
                return nil
            }
            req.timeoutInterval = 5
            return req
        }()
        let retryLogoutTemplate = revokeRemote && SupabaseConfig.isConfigured
            ? makeRequest(path: "/auth/v1/logout?scope=global", method: "POST", useAuthHeader: false)
            : nil

        sessionGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        accessToken = nil
        refreshToken = nil
        recoveryAccessToken = nil
        pendingEmailConfirmation = nil
        currentUserId = nil
        currentRole = "student"

        guard logoutRequest != nil || refreshRequest != nil else { return }
        Task {
            var needsRefresh = (logoutRequest == nil)
            if let req = logoutRequest,
               let (_, res) = try? await URLSession.shared.data(for: req),
               let http = res as? HTTPURLResponse,
               http.statusCode == 401 {
                needsRefresh = true
            }
            guard needsRefresh,
                  let rReq = refreshRequest,
                  let (data, res) = try? await URLSession.shared.data(for: rReq),
                  let http = res as? HTTPURLResponse,
                  http.statusCode < 400,
                  let auth = try? JSONDecoder().decode(AuthResponse.self, from: data),
                  let freshToken = auth.access_token, !freshToken.isEmpty,
                  var retryReq = retryLogoutTemplate else {
                return
            }
            retryReq.timeoutInterval = 5
            retryReq.setValue("Bearer \(freshToken)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: retryReq)
        }
    }

    func saveProfileDetails(
        fullName: String? = nil,
        role: String? = nil,
        homeCountry: String? = nil,
        targetCountry: String? = nil,
        targetUniversity: String? = nil,
        degree: String? = nil,
        year: String? = nil,
        bio: String? = nil,
        languages: [String]? = nil,
        isOnline: Bool? = nil,
        lastOnlineAt: String? = nil,
        eduEmail: String? = nil,
        studentStage: String? = nil,
        acceptAsync: Bool? = nil,
        acceptCalls: Bool? = nil,
        acceptPickup: Bool? = nil,
        availableDays: [String]? = nil,
        availableStart: String? = nil,
        availableEnd: String? = nil,
        availableTz: String? = nil,
        calendarConnected: Bool? = nil
    ) async throws {
        // Pre-send UX cap only; server enforces profiles_bio_max_len_chk.
        if let bio {
            try Self.validateMaxLength(bio, max: ClientInputLimits.profileBio, fieldName: "Bio")
        }
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        var corePayload: [String: Any] = [:]
        if let fullName { corePayload["full_name"] = fullName }
        if let role { corePayload["role"] = role }
        if let homeCountry { corePayload["home_country"] = homeCountry }
        if let targetCountry { corePayload["target_country"] = targetCountry }
        if let targetUniversity { corePayload["target_university"] = targetUniversity }
        if let degree { corePayload["degree"] = degree }
        if let year { corePayload["year"] = year }
        if let bio { corePayload["bio"] = bio }
        if let languages { corePayload["languages"] = languages }
        if let isOnline { corePayload["is_online"] = isOnline }
        _ = eduEmail // Server-managed via OTP Edge Function (Migration 023 blocks direct PATCH).

        var payload = corePayload
        if let studentStage { payload["student_stage"] = studentStage }
        if let acceptAsync { payload["accept_async"] = acceptAsync }
        if let acceptCalls { payload["accept_calls"] = acceptCalls }
        if let acceptPickup { payload["accept_pickup"] = acceptPickup }
        if let availableDays { payload["available_days"] = availableDays }
        if let availableStart { payload["available_start"] = availableStart }
        if let availableEnd { payload["available_end"] = availableEnd }
        if let availableTz { payload["available_tz"] = availableTz }
        if let calendarConnected { payload["calendar_connected"] = calendarConnected }
        if let lastOnlineAt { payload["last_online_at"] = lastOnlineAt }
        guard !payload.isEmpty else { return }

        let body = try JSONSerialization.data(withJSONObject: payload)
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/profiles?id=eq.\(encodedUid)", method: "PATCH", body: body) else { return }
        do {
            try await perform(req)
        } catch {
            let nsErr = error as NSError
            let msg = nsErr.localizedDescription.lowercased()
            let pgCode = (nsErr.userInfo["pgCode"] as? String)?.lowercased() ?? ""
            let isMissingColumn = (nsErr.code == 400 || nsErr.code == 404) && (
                pgCode == "42703" || pgCode == "pgrst204" ||
                msg.contains("does not exist") || msg.contains("schema cache")
            )
            // Fall back to core schema columns if the remote DB hasn't run additive ALTER TABLE migrations yet.
            guard isMissingColumn, payload.count > corePayload.count else { throw error }
            if !corePayload.isEmpty {
                let fallbackBody = try JSONSerialization.data(withJSONObject: corePayload)
                if let fallbackReq = makeRequest(path: "/rest/v1/profiles?id=eq.\(encodedUid)", method: "PATCH", body: fallbackBody) {
                    try await perform(fallbackReq)
                    return
                }
            }
            throw NSError(
                domain: "SupabaseAPI",
                code: nsErr.code,
                userInfo: [NSLocalizedDescriptionKey: "Database migration pending: run docs/supabase_schema.sql in Supabase SQL Editor to sync extended profile fields."]
            )
        }
    }

    func strictNormalizedJPEGData(from raw: Data, maxDimension: CGFloat = 1600, quality: CGFloat = 0.78) throws -> Data {
        let decodeError = NSError(
            domain: "SupabaseStorage",
            code: 400,
            userInfo: [NSLocalizedDescriptionKey: "Invalid image data; could not decode JPEG."]
        )
        guard let image = UIImage(data: raw),
              image.size.width > 0,
              image.size.height > 0 else {
            throw decodeError
        }
        let size = image.size
        let longest = max(size.width, size.height)
        let targetSize: CGSize = longest > maxDimension
            ? CGSize(width: size.width * maxDimension / longest, height: size.height * maxDimension / longest)
            : size
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = resized.jpegData(compressionQuality: quality), !jpeg.isEmpty else {
            throw decodeError
        }
        return jpeg
    }

    func normalizedJPEGData(from raw: Data, maxDimension: CGFloat = 1600, quality: CGFloat = 0.78) -> Data {
        (try? strictNormalizedJPEGData(from: raw, maxDimension: maxDimension, quality: quality)) ?? raw
    }

    func fetchApprovedMentors() async throws -> [RemoteProfile] {
        guard SupabaseConfig.isConfigured else { return [] }
        var path = "/rest/v1/profiles?select=\(publicProfileSelect)&role=eq.mentor&status=eq.approved&order=aura.desc"
        if let uid = currentUserId, !uid.isEmpty {
            path += "&id=neq.\(Self.encodePostgRESTFilterValue(uid))"
        }
        guard let req = makeRequest(path: path) else { return [] }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteProfile].self, from: data)
    }

    func fetchChatThreads() async throws -> [RemoteChatThread] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/chat_threads?or=(student_id.eq.\(encodedUid),mentor_id.eq.\(encodedUid))&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteChatThread].self, from: data)
    }

    func createOrGetThread(studentId: String? = nil, mentorId: String) async throws -> RemoteChatThread? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        let sId = studentId ?? uid
        guard sId != mentorId else {
            throw NSError(domain: "SupabaseChat", code: 400, userInfo: [NSLocalizedDescriptionKey: "You cannot start a chat with yourself."])
        }
        let encodedStudentId = Self.encodePostgRESTFilterValue(sId)
        let encodedMentorId = Self.encodePostgRESTFilterValue(mentorId)
        if let checkReq = makeRequest(path: "/rest/v1/chat_threads?student_id=eq.\(encodedStudentId)&mentor_id=eq.\(encodedMentorId)&limit=1") {
            let cData = try await perform(checkReq)
            if let existing = try? JSONDecoder().decode([RemoteChatThread].self, from: cData), let first = existing.first {
                return first
            }
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "student_id": sId,
            "mentor_id": mentorId
        ])
        guard var req = makeRequest(path: "/rest/v1/chat_threads?on_conflict=student_id,mentor_id", method: "POST", body: body) else { return nil }
        req.setValue("resolution=ignore-duplicates,return=representation", forHTTPHeaderField: "Prefer")
        let data = try await perform(req)
        if let created = try JSONDecoder().decode([RemoteChatThread].self, from: data).first {
            return created
        }
        if let fallbackReq = makeRequest(path: "/rest/v1/chat_threads?student_id=eq.\(encodedStudentId)&mentor_id=eq.\(encodedMentorId)&limit=1") {
            let fallbackData = try await perform(fallbackReq)
            return try JSONDecoder().decode([RemoteChatThread].self, from: fallbackData).first
        }
        return nil
    }

    func fetchMessages(threadId: String) async throws -> [RemoteChatMessage] {
        guard SupabaseConfig.isConfigured else { return [] }
        let encodedThreadId = Self.encodePostgRESTFilterValue(threadId)
        guard let req = makeRequest(path: "/rest/v1/chat_messages?thread_id=eq.\(encodedThreadId)&order=created_at.asc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteChatMessage].self, from: data)
    }

    static func sanitizedChatAttachmentFilename(_ filename: String) -> String {
        let asciiMapped = filename.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isASCIIAlnum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            let isAllowedPunct = v == 0x2E || v == 0x5F || v == 0x2D
            return (isASCIIAlnum || isAllowedPunct) ? Character(scalar) : "_"
        }
        var cleaned = String(asciiMapped)
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "_")
        }
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        return cleaned.isEmpty ? "file" : cleaned
    }

    func uploadChatAttachment(data: Data, filename: String, contentType: String) async throws -> String? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId?.lowercased() else { return nil }
        let safeFile = Self.sanitizedChatAttachmentFilename(filename)
        let isImage = contentType.hasPrefix("image/")
        let payloadData = isImage ? try strictNormalizedJPEGData(from: data) : data
        let finalContentType = isImage ? "image/jpeg" : contentType
        let safeName = "\(uid)/\(UUID().uuidString.lowercased())_\(safeFile)"
        guard var req = makeRequest(path: "/storage/v1/object/chat-attachments/\(safeName)", method: "POST", body: payloadData, contentType: finalContentType) else { return nil }
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        try await perform(req)
        return "\(SupabaseConfig.url)/storage/v1/object/authenticated/chat-attachments/\(safeName)"
    }

    func setMyAvatarURL() async throws -> String {
        guard SupabaseConfig.isConfigured else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Supabase is not configured."])
        }
        let body = Data("{}".utf8)
        guard let req = makeRequest(path: "/rest/v1/rpc/set_my_avatar_url", method: "POST", body: body) else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid avatar RPC URL."])
        }
        let data = try await perform(req)
        let rawURL = try JSONDecoder().decode(String.self, from: data)
        guard let validated = Self.validatedAvatarURL(rawURL) else {
            throw NSError(domain: "SupabaseStorage", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid or untrusted avatar URL returned by server."])
        }
        return validated.absoluteString
    }

    func submitStudentID(key: String) async throws -> String {
        guard SupabaseConfig.isConfigured else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Supabase is not configured."])
        }
        let body = try JSONSerialization.data(withJSONObject: ["key": key])
        guard let req = makeRequest(path: "/rest/v1/rpc/submit_student_id", method: "POST", body: body) else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid student ID RPC URL."])
        }
        let data = try await perform(req)
        let rawURL = try JSONDecoder().decode(String.self, from: data)
        guard let objectPath = Self.validatedPrivateStorageObjectPath(from: rawURL),
              objectPath.hasPrefix("mentor-ids/") else {
            throw NSError(domain: "SupabaseStorage", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid or untrusted student ID URL returned by server."])
        }
        return try Self.validatedSupabaseURL(rawURL).absoluteString
    }

    func uploadAvatar(imageData: Data) async throws -> String? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId?.lowercased() else { return nil }
        let compressed = try strictNormalizedJPEGData(from: imageData, maxDimension: 600, quality: 0.78)
        guard var req = makeRequest(path: "/storage/v1/object/avatars/\(uid).jpg", method: "POST", body: compressed, contentType: "image/jpeg") else { return nil }
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        try await perform(req)
        return try await setMyAvatarURL()
    }

    nonisolated static func validatedSupabaseURL(_ rawUrl: String, projectURLString: String = SupabaseConfig.url) throws -> URL {
        let invalidError = NSError(
            domain: "SupabaseStorage",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Invalid or untrusted Supabase URL"]
        )
        guard !rawUrl.isEmpty,
              rawUrl == rawUrl.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawUrl.contains("\\"),
              let baseComponents = URLComponents(string: projectURLString),
              baseComponents.scheme?.lowercased() == "https",
              let expectedHost = baseComponents.host?.lowercased(),
              !expectedHost.isEmpty,
              let components = URLComponents(string: rawUrl),
              let componentURL = components.url,
              let parsedURL = URL(string: rawUrl),
              components.scheme?.lowercased() == "https",
              componentURL.scheme?.lowercased() == "https",
              parsedURL.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              componentURL.user == nil,
              componentURL.password == nil,
              parsedURL.user == nil,
              parsedURL.password == nil,
              components.port == baseComponents.port,
              componentURL.port == baseComponents.port,
              parsedURL.port == baseComponents.port,
              let host = components.host?.lowercased(),
              host == expectedHost,
              components.percentEncodedHost?.lowercased() == expectedHost,
              componentURL.host?.lowercased() == expectedHost,
              parsedURL.host?.lowercased() == expectedHost else {
            throw invalidError
        }
        return parsedURL
    }

    nonisolated static func validatedAvatarURL(_ rawUrl: String?, projectURLString: String = SupabaseConfig.url) -> URL? {
        guard let rawUrl, !rawUrl.isEmpty,
              let validated = try? Self.validatedSupabaseURL(rawUrl, projectURLString: projectURLString),
              let components = URLComponents(url: validated, resolvingAgainstBaseURL: false),
              components.fragment == nil else {
            return nil
        }
        let pathOnly = components.percentEncodedPath
        let avatarPrefix = "/storage/v1/object/public/avatars/"
        guard !pathOnly.contains("%"),
              !pathOnly.contains(".."),
              !pathOnly.contains("//"),
              pathOnly.hasPrefix(avatarPrefix) else {
            return nil
        }
        let filename = String(pathOnly.dropFirst(avatarPrefix.count))
        guard !filename.contains("/"),
              filename.lowercased().hasSuffix(".jpg") else {
            return nil
        }
        let uuidPart = String(filename.dropLast(4))
        guard UUID(uuidString: uuidPart) != nil else {
            return nil
        }
        if let rawQuery = components.percentEncodedQuery {
            guard rawQuery.hasPrefix("t="),
                  rawQuery.count > 2,
                  rawQuery.dropFirst(2).allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
                return nil
            }
        }
        return validated
    }

    nonisolated static func canonicalMentorIDStorageURL(forProfileId profileId: String, projectURLString: String = SupabaseConfig.url) -> String? {
        let trimmed = profileId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: trimmed) != nil else { return nil }
        let baseURL = projectURLString.hasSuffix("/") ? String(projectURLString.dropLast()) : projectURLString
        let candidate = "\(baseURL)/storage/v1/object/authenticated/mentor-ids/\(trimmed.lowercased()).jpg"
        return (try? Self.validatedSupabaseURL(candidate, projectURLString: projectURLString))?.absoluteString
    }

    private static func isSafeStoragePathSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty,
              !segment.hasPrefix("."),
              !segment.contains("..") else {
            return false
        }
        return segment.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x2E || v == 0x5F || v == 0x2D
        }
    }

    static func validatedPrivateStorageObjectPath(from storageUrl: String, projectURLString: String = SupabaseConfig.url) -> String? {
        guard let validatedInputURL = try? Self.validatedSupabaseURL(storageUrl, projectURLString: projectURLString),
              let inputComponents = URLComponents(url: validatedInputURL, resolvingAgainstBaseURL: false),
              inputComponents.query == nil,
              inputComponents.fragment == nil else {
            return nil
        }
        let pathOnly = inputComponents.percentEncodedPath
        guard !pathOnly.contains("%"),
              !pathOnly.contains(".."),
              !pathOnly.contains("//") else {
            return nil
        }

        let authChatPrefix = "/storage/v1/object/authenticated/chat-attachments/"
        let authMentorPrefix = "/storage/v1/object/authenticated/mentor-ids/"
        let pubMentorPrefix = "/storage/v1/object/public/mentor-ids/"

        if pathOnly.hasPrefix(authChatPrefix) {
            let sub = String(pathOnly.dropFirst(authChatPrefix.count))
            let parts = sub.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2,
                  UUID(uuidString: parts[0]) != nil,
                  isSafeStoragePathSegment(parts[1]) else {
                return nil
            }
            return "chat-attachments/\(parts[0])/\(parts[1])"
        }

        if pathOnly.hasPrefix(authMentorPrefix) || pathOnly.hasPrefix(pubMentorPrefix) {
            let prefix = pathOnly.hasPrefix(authMentorPrefix) ? authMentorPrefix : pubMentorPrefix
            let sub = String(pathOnly.dropFirst(prefix.count))
            let parts = sub.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 1,
                  isSafeStoragePathSegment(parts[0]) else {
                return nil
            }
            return "mentor-ids/\(parts[0])"
        }

        return nil
    }

    func signedStorageURL(from storageUrl: String) async -> URL? {
        guard let objectPath = Self.validatedPrivateStorageObjectPath(from: storageUrl),
              let body = try? JSONSerialization.data(withJSONObject: ["expiresIn": 3600]),
              let req = makeRequest(path: "/storage/v1/object/sign/\(objectPath)", method: "POST", body: body),
              let data = try? await perform(req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let signedPath = json["signedURL"] as? String else {
            return nil
        }
        let baseURL = SupabaseConfig.url.hasSuffix("/") ? String(SupabaseConfig.url.dropLast()) : SupabaseConfig.url
        let candidateSignedString: String
        if signedPath.contains("://") {
            candidateSignedString = signedPath
        } else if signedPath.hasPrefix("/storage/v1") {
            candidateSignedString = "\(baseURL)\(signedPath)"
        } else {
            let leading = signedPath.hasPrefix("/") ? signedPath : "/\(signedPath)"
            candidateSignedString = "\(baseURL)/storage/v1\(leading)"
        }
        return try? Self.validatedSupabaseURL(candidateSignedString)
    }

    func signedChatAttachmentURL(from authenticatedUrl: String) async -> URL? {
        guard let objectPath = Self.validatedPrivateStorageObjectPath(from: authenticatedUrl),
              objectPath.hasPrefix("chat-attachments/") else {
            return nil
        }
        return await signedStorageURL(from: authenticatedUrl)
    }

    func fetchAuthenticatedData(from storageUrl: String) async throws -> Data {
        guard let objectPath = Self.validatedPrivateStorageObjectPath(from: storageUrl) else {
            throw NSError(
                domain: "SupabaseStorage",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid or untrusted storage attachment URL"]
            )
        }
        if let signed = await signedStorageURL(from: storageUrl) {
            let (data, res) = try await URLSession.shared.data(from: signed)
            if let http = res as? HTTPURLResponse, http.statusCode < 400 {
                return data
            }
        }
        let baseURL = SupabaseConfig.url.hasSuffix("/") ? String(SupabaseConfig.url.dropLast()) : SupabaseConfig.url
        let canonicalURL = try Self.validatedSupabaseURL("\(baseURL)/storage/v1/object/authenticated/\(objectPath)")
        var req = URLRequest(url: canonicalURL)
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        if let token = accessToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return try await perform(req)
    }

    private struct SendChatMessageEnvelope<Message: Decodable>: Decodable {
        let message: Message
    }

    private func performChatMessageSend(_ req: URLRequest) async throws -> Data {
        do {
            return try await perform(req)
        } catch let error as NSError where error.domain == "SupabaseAPI" && (error.code == 422 || error.code == 503) {
            let modCode = error.userInfo["pgCode"] as? String
            if error.code == 422 || modCode == "moderation_unavailable" {
                throw ChatModerationError.blocked(code: modCode, serverMessage: error.localizedDescription)
            }
            throw error
        }
    }

    func sendChatMessage(threadId: String, text: String, imageUrl: String? = nil, pdfName: String? = nil, pdfUrl: String? = nil) async throws {
        // Pre-send UX cap only; server enforces chat_messages length and moderation rules.
        try Self.validateMaxLength(text, max: ClientInputLimits.chatMessage, fieldName: "Message")
        let validateChatAttachment: (String) throws -> String = { rawUrl in
            guard let objectPath = Self.validatedPrivateStorageObjectPath(from: rawUrl),
                  objectPath.hasPrefix("chat-attachments/") else {
                throw NSError(
                    domain: "SupabaseStorage",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid chat attachment URL"]
                )
            }
            return try Self.validatedSupabaseURL(rawUrl).absoluteString
        }
        let validatedImageUrl = try imageUrl.map(validateChatAttachment)
        let validatedPdfUrl = try pdfUrl.map(validateChatAttachment)
        guard SupabaseConfig.isConfigured, currentUserId != nil else { return }
        var payload: [String: Any] = [
            "kind": "dm",
            "target_id": threadId,
            "text": text
        ]
        if let validatedImageUrl { payload["image_url"] = validatedImageUrl }
        if let pdfName { payload["pdf_name"] = pdfName }
        if let validatedPdfUrl { payload["pdf_url"] = validatedPdfUrl }
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard let req = makeRequest(path: "/functions/v1/send-chat-message", method: "POST", body: body) else { return }
        _ = try await performChatMessageSend(req)
    }

    func createBooking(
        mentorId: String,
        tier: String,
        priceEur: Int = 0,
        scheduledAt: Date,
        slotLabel: String,
        notes: String
    ) async throws -> RemoteBooking? {
        // Server is the sole authority for booking price/status and length enforcement (F-07);
        // priceEur is ignored and never sent in the payload, and caps below are client UX guards only.
        _ = priceEur
        try Self.validateMaxLength(slotLabel, max: ClientInputLimits.bookingSlotLabel, fieldName: "Booking slot label")
        try Self.validateMaxLength(notes, max: ClientInputLimits.bookingNotes, fieldName: "Booking notes")
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        guard uid != mentorId else {
            throw NSError(domain: "SupabaseBooking", code: 400, userInfo: [NSLocalizedDescriptionKey: "You cannot book a session with yourself."])
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "mentor_id": mentorId,
            "tier": tier,
            "scheduled_at": BTDTStore.iso8601String(from: scheduledAt),
            "slot_label": slotLabel,
            "notes": notes
        ])
        guard let req = makeRequest(path: "/functions/v1/create-booking", method: "POST", body: body) else { return nil }
        let data = try await performChatMessageSend(req)
        return try JSONDecoder().decode(RemoteBooking.self, from: data)
    }

    func fetchBookings() async throws -> [RemoteBooking] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/bookings?or=(student_id.eq.\(encodedUid),mentor_id.eq.\(encodedUid))&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteBooking].self, from: data)
    }

    func updateBookingStatus(id: String, status: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let body = try JSONSerialization.data(withJSONObject: ["status": status])
        let encodedId = Self.encodePostgRESTFilterValue(id)
        guard let req = makeRequest(path: "/rest/v1/bookings?id=eq.\(encodedId)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func fetchPeerGroups() async throws -> [RemotePeerGroup] {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/rest/v1/peer_groups?order=name.asc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemotePeerGroup].self, from: data)
    }

    func createPeerGroup(name: String, university: String, homeCountry: String) async throws -> RemotePeerGroup? {
        guard SupabaseConfig.isConfigured else { return nil }
        let body = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "university": university,
            "home_country": homeCountry
        ])
        guard var req = makeRequest(path: "/rest/v1/peer_groups", method: "POST", body: body) else { return nil }
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let data = try await perform(req)
        return try JSONDecoder().decode([RemotePeerGroup].self, from: data).first
    }

    func fetchMyGroupMemberships() async throws -> [RemoteGroupMembership] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/group_memberships?user_id=eq.\(encodedUid)") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteGroupMembership].self, from: data)
    }

    func requestGroupJoin(groupId: String) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let payload: [String: Any] = [
            "group_id": groupId,
            "user_id": uid,
            "status": "pending"
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        guard var req = makeRequest(path: "/rest/v1/group_memberships?on_conflict=group_id,user_id", method: "POST", body: body) else { return }
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        try await perform(req)
    }

    func fetchPeerGroupMessages(
        groupId: String,
        afterCreatedAt: String? = nil,
        afterId: String? = nil
    ) async throws -> [RemotePeerGroupMessage] {
        guard SupabaseConfig.isConfigured else { return [] }
        let encodedGroupId = Self.encodePostgRESTFilterValue(groupId)
        var cursorFilter = ""
        if let afterCreatedAt, !afterCreatedAt.isEmpty, let afterId, !afterId.isEmpty {
            let encodedTs = Self.encodePostgRESTFilterValue(afterCreatedAt)
            let encodedId = Self.encodePostgRESTFilterValue(afterId)
            cursorFilter = "&or=(created_at.gt.\(encodedTs),and(created_at.eq.\(encodedTs),id.gt.\(encodedId)))"
        }
        guard let req = makeRequest(
            path: "/rest/v1/peer_group_messages?group_id=eq.\(encodedGroupId)\(cursorFilter)&select=id,group_id,sender_id,content,created_at,sender:profiles!sender_id(id,full_name,role,home_country,target_university),reports:peer_group_message_reports(id,reporter_id,reason,created_at)&order=created_at.asc,id.asc"
        ) else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemotePeerGroupMessage].self, from: data)
    }

    func sendPeerGroupMessage(groupId: String, content: String) async throws -> RemotePeerGroupMessage? {
        // Pre-send UX cap only; server enforces peer_group_messages length and moderation rules.
        try Self.validateMaxLength(content, max: ClientInputLimits.peerGroupMessage, fieldName: "Message")
        guard SupabaseConfig.isConfigured, currentUserId != nil else { return nil }
        let body = try JSONSerialization.data(withJSONObject: [
            "kind": "group",
            "target_id": groupId,
            "text": content
        ])
        guard let req = makeRequest(
            path: "/functions/v1/send-chat-message",
            method: "POST",
            body: body
        ) else { return nil }
        let data = try await performChatMessageSend(req)
        return try JSONDecoder().decode(SendChatMessageEnvelope<RemotePeerGroupMessage>.self, from: data).message
    }

    func fetchPeerGroupMembers(groupId: String) async throws -> [RemotePeerGroupMember] {
        guard SupabaseConfig.isConfigured else { return [] }
        let encodedGroupId = Self.encodePostgRESTFilterValue(groupId)
        guard let req = makeRequest(
            path: "/rest/v1/group_memberships?group_id=eq.\(encodedGroupId)&status=eq.approved&select=id,group_id,user_id,status,member:profiles!user_id(id,full_name,role,home_country,target_university)&order=created_at.asc"
        ) else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemotePeerGroupMember].self, from: data)
    }

    func reportPeerGroupMessage(messageId: String, reason: String = "Inappropriate or off-platform content") async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let body = try JSONSerialization.data(withJSONObject: [
            "message_id": messageId,
            "reporter_id": uid,
            "reason": reason
        ])
        guard var req = makeRequest(
            path: "/rest/v1/peer_group_message_reports?on_conflict=message_id,reporter_id",
            method: "POST",
            body: body
        ) else { return }
        req.setValue("resolution=ignore-duplicates", forHTTPHeaderField: "Prefer")
        try await perform(req)
    }

    func deletePeerGroupMessage(messageId: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let encodedMessageId = Self.encodePostgRESTFilterValue(messageId)
        guard let req = makeRequest(path: "/rest/v1/peer_group_messages?id=eq.\(encodedMessageId)", method: "DELETE") else {
            return
        }
        try await perform(req)
    }

    func dismissPeerGroupMessageReports(messageId: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let encodedMessageId = Self.encodePostgRESTFilterValue(messageId)
        guard let req = makeRequest(path: "/rest/v1/peer_group_message_reports?message_id=eq.\(encodedMessageId)", method: "DELETE") else {
            return
        }
        try await perform(req)
    }

    func fetchMentorReviews(mentorId: String) async throws -> [RemoteMentorReview] {
        guard SupabaseConfig.isConfigured else { return [] }
        let encodedMentorId = Self.encodePostgRESTFilterValue(mentorId)
        guard let req = makeRequest(
            path: "/rest/v1/mentor_reviews?mentor_id=eq.\(encodedMentorId)&select=id,booking_id,student_id,mentor_id,rating,comment,created_at,student:profiles!student_id(id,full_name)&order=created_at.desc"
        ) else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteMentorReview].self, from: data)
    }

    func fetchMyReviewedBookingIds() async throws -> Set<String> {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/mentor_reviews?student_id=eq.\(encodedUid)&select=booking_id") else {
            return []
        }
        let data = try await perform(req)
        let refs = try JSONDecoder().decode([RemoteReviewedBookingRef].self, from: data)
        return Set(refs.map(\.booking_id))
    }

    func submitMentorReview(bookingId: String, mentorId: String, rating: Int, comment: String) async throws -> RemoteMentorReview? {
        // Server (create-review + mod_create_review) is the authority for student_id, eligibility, length, and moderation.
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return nil }
        guard uid != mentorId else {
            throw NSError(domain: "SupabaseReview", code: 400, userInfo: [NSLocalizedDescriptionKey: "You cannot review yourself."])
        }
        let clampedRating = min(10, max(1, rating))
        let trimmedComment = String(comment.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        let body = try JSONSerialization.data(withJSONObject: [
            "booking_id": bookingId,
            "mentor_id": mentorId,
            "rating": clampedRating,
            "comment": trimmedComment
        ])
        guard let req = makeRequest(
            path: "/functions/v1/create-review",
            method: "POST",
            body: body
        ) else { return nil }
        let data = try await performChatMessageSend(req)
        return try JSONDecoder().decode(RemoteMentorReview.self, from: data)
    }

    func fetchMentorBusySlots(mentorId: String) async throws -> [DateInterval] {
        guard SupabaseConfig.isConfigured else { return [] }
        let nowIso = BTDTStore.iso8601String(from: Date())
        let encodedMentorId = Self.encodePostgRESTFilterValue(mentorId)
        let encodedNow = Self.encodePostgRESTFilterValue(nowIso)
        guard let req = makeRequest(
            path: "/rest/v1/mentor_busy_slots?mentor_id=eq.\(encodedMentorId)&end_at=gte.\(encodedNow)&select=start_at,end_at&order=start_at.asc"
        ) else {
            return []
        }
        let data = try await perform(req)
        let rows = try JSONDecoder().decode([RemoteBusySlot].self, from: data)
        return rows.compactMap { row in
            guard let start = BTDTStore.parseISO8601(row.start_at),
                  let end = BTDTStore.parseISO8601(row.end_at),
                  end > start else { return nil }
            return DateInterval(start: start, end: end)
        }
    }

    func clearMyBusySlots() async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/mentor_busy_slots?mentor_id=eq.\(encodedUid)", method: "DELETE") else {
            return
        }
        try await perform(req)
    }

    func replaceMyBusySlots(_ intervals: [DateInterval]) async throws {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return }
        let chunked = CalendarSyncManager.chunkIntervals(intervals)
        try await clearMyBusySlots()
        guard !chunked.isEmpty else { return }
        let rows: [[String: String]] = chunked.map { interval in
            [
                "mentor_id": uid,
                "start_at": BTDTStore.iso8601String(from: interval.start),
                "end_at": BTDTStore.iso8601String(from: interval.end)
            ]
        }
        let body = try JSONSerialization.data(withJSONObject: rows)
        guard let req = makeRequest(path: "/rest/v1/mentor_busy_slots", method: "POST", body: body) else { return }
        try await perform(req)
    }

    func fetchKitTasks() async throws -> [RemoteKitTask] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/kit_tasks?user_id=eq.\(encodedUid)&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteKitTask].self, from: data)
    }

    func fetchMentorAssignedTasks() async throws -> [RemoteKitTask] {
        guard SupabaseConfig.isConfigured, let uid = currentUserId else { return [] }
        let encodedUid = Self.encodePostgRESTFilterValue(uid)
        guard let req = makeRequest(path: "/rest/v1/kit_tasks?mentor_id=eq.\(encodedUid)&order=created_at.desc") else {
            return []
        }
        let data = try await perform(req)
        return try JSONDecoder().decode([RemoteKitTask].self, from: data)
    }

    func upsertKitTask(id: String, phase: String, title: String, subtitle: String, mentorNote: String, isDone: Bool, targetUserId: String? = nil, mentorId: String? = nil) async throws {
        // Pre-send UX caps only; server enforces kit_tasks CHECK constraints.
        try Self.validateMaxLength(title, max: ClientInputLimits.kitTaskTitle, fieldName: "Task title")
        try Self.validateMaxLength(mentorNote, max: ClientInputLimits.kitTaskNote, fieldName: "Mentor note")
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
        guard var req = makeRequest(path: "/rest/v1/kit_tasks?on_conflict=id", method: "POST", body: body) else { return }
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        try await perform(req)
    }

    func createKitTask(id: String, phase: String, title: String, subtitle: String, mentorNote: String) async throws {
        // Pre-send UX caps only; server enforces kit_tasks CHECK constraints.
        try Self.validateMaxLength(title, max: ClientInputLimits.kitTaskTitle, fieldName: "Task title")
        try Self.validateMaxLength(mentorNote, max: ClientInputLimits.kitTaskNote, fieldName: "Mentor note")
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

    func deleteKitTask(id: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let encodedId = Self.encodePostgRESTFilterValue(id)
        guard let req = makeRequest(path: "/rest/v1/kit_tasks?id=eq.\(encodedId)", method: "DELETE") else { return }
        try await perform(req)
    }

    func uploadStudentID(imageData: Data) async throws -> String? {
        guard SupabaseConfig.isConfigured, let uid = currentUserId?.lowercased() else { return nil }
        let normalized = try strictNormalizedJPEGData(from: imageData, maxDimension: 1800, quality: 0.82)
        let key = "\(uid).jpg"
        guard var req = makeRequest(path: "/storage/v1/object/mentor-ids/\(key)", method: "POST", body: normalized, contentType: "image/jpeg") else { return nil }
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        try await perform(req)
        return try await submitStudentID(key: key)
    }

    func updateGroupMembership(id: String, status: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        var payload: [String: Any] = ["status": status]
        if let uid = currentUserId, !uid.isEmpty {
            payload["reviewed_by"] = uid
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let encodedId = Self.encodePostgRESTFilterValue(id)
        guard let req = makeRequest(path: "/rest/v1/group_memberships?id=eq.\(encodedId)", method: "PATCH", body: body) else { return }
        try await perform(req)
    }

    func sendEduOTP(email: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let body = try JSONSerialization.data(withJSONObject: ["edu_email": clean])
        guard let req = makeRequest(path: "/functions/v1/send-edu-otp", method: "POST", body: body) else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid verification endpoint URL."])
        }
        try await perform(req)
    }

    enum AccountDeletionError: LocalizedError {
        case reauthRequired(String)
        case lastAdmin(String)
        case accountMismatch
        case deletionInProgress
        case serverError(String)

        var errorDescription: String? {
            switch self {
            case .reauthRequired(let msg): return msg
            case .lastAdmin(let msg): return msg
            case .accountMismatch:
                return String(localized: "account.delete.error.mismatch", defaultValue: "The re-authenticated account does not match your signed-in account.")
            case .deletionInProgress:
                return String(localized: "account.delete.error.in_progress", defaultValue: "Account deletion is already in progress. Tap Delete Account to finish deleting your account.")
            case .serverError(let msg): return msg
            }
        }
    }

    private static func isAccountDeletionInProgressError(_ error: Error) -> Bool {
        let nsErr = error as NSError
        guard nsErr.domain == "SupabaseAPI" else { return false }
        let pgCode = nsErr.userInfo["pgCode"] as? String
        return pgCode == "42501" && nsErr.localizedDescription.localizedCaseInsensitiveContains("Account deletion is in progress")
    }

    func reauthenticateWithPassword(email: String, password: String) async throws {
        guard SupabaseConfig.isConfigured, let expectedUid = currentUserId?.lowercased(), !expectedUid.isEmpty else {
            throw AccountDeletionError.serverError("No active session.")
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=password", method: "POST", body: body, useAuthHeader: false) else {
            throw AccountDeletionError.serverError("Invalid authentication endpoint URL.")
        }
        let auth: AuthResponse
        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .signIn)
        }
        guard let returnedUid = auth.user?.id.lowercased(), returnedUid == expectedUid else {
            throw AccountDeletionError.accountMismatch
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)
    }

    private static func decodeJwtSubject(from jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = json["sub"] as? String,
              !sub.isEmpty else {
            return nil
        }
        return sub
    }

    private struct CurrentAuthUserIdentities: Decodable {
        struct Identity: Decodable {
            let provider: String?
            let id: String?
            let identity_id: String?
        }
        let id: String
        let email: String?
        let identities: [Identity]?
    }

    func fetchCurrentAuthEmail() async -> String? {
        guard SupabaseConfig.isConfigured,
              let req = makeRequest(path: "/auth/v1/user", method: "GET"),
              let data = try? await perform(req),
              let currentUser = try? JSONDecoder().decode(CurrentAuthUserIdentities.self, from: data),
              let email = currentUser.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else {
            return nil
        }
        return email
    }

    func reauthenticateWithApple(idToken: String, rawNonce: String) async throws {
        guard SupabaseConfig.isConfigured, let expectedUid = currentUserId?.lowercased(), !expectedUid.isEmpty else {
            throw AccountDeletionError.serverError("No active session.")
        }
        guard !rawNonce.isEmpty else {
            throw AccountDeletionError.serverError("Missing Apple re-authentication nonce.")
        }
        // Pre-verify the Apple subject matches an existing Apple identity on the signed-in user
        // BEFORE calling /auth/v1/token?grant_type=id_token so a mismatched unregistered Apple ID
        // can never auto-create a stray auth.users / profiles account (R-1 Finding 6c).
        guard let tokenSub = Self.decodeJwtSubject(from: idToken),
              let userReq = makeRequest(path: "/auth/v1/user", method: "GET") else {
            throw AccountDeletionError.accountMismatch
        }
        let userData = try await perform(userReq)
        let currentUser = try JSONDecoder().decode(CurrentAuthUserIdentities.self, from: userData)
        guard currentUser.id.lowercased() == expectedUid else {
            throw AccountDeletionError.accountMismatch
        }
        let linkedAppleSubs = (currentUser.identities ?? [])
            .filter { $0.provider?.lowercased() == "apple" }
            .compactMap { $0.id }
        guard linkedAppleSubs.contains(tokenSub) else {
            throw AccountDeletionError.accountMismatch
        }

        let body = try JSONSerialization.data(withJSONObject: [
            "provider": "apple",
            "id_token": idToken,
            "nonce": rawNonce
        ])
        guard let req = makeRequest(path: "/auth/v1/token?grant_type=id_token", method: "POST", body: body, useAuthHeader: false) else {
            throw AccountDeletionError.serverError("Invalid authentication endpoint URL.")
        }
        let auth: AuthResponse
        do {
            let data = try await perform(req, retryOnUnauthorized: false)
            auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            throw mappedAuthError(error, context: .oauthApple)
        }
        guard let returnedUid = auth.user?.id.lowercased(), returnedUid == expectedUid else {
            throw AccountDeletionError.accountMismatch
        }
        try persistSessionTokens(accessToken: auth.access_token, refreshToken: auth.refresh_token)
    }

    func deleteAccount() async throws {
        guard SupabaseConfig.isConfigured, currentUserId != nil else {
            throw AccountDeletionError.serverError("No active session.")
        }
        let body = try JSONSerialization.data(withJSONObject: ["confirm": "DELETE"])
        guard let req = makeRequest(path: "/functions/v1/delete-account", method: "POST", body: body) else {
            throw AccountDeletionError.serverError("Invalid account deletion endpoint URL.")
        }
        do {
            _ = try await perform(req)
        } catch let error as NSError where error.domain == "SupabaseAPI" {
            let serverCode = error.userInfo["pgCode"] as? String
            if error.code == 403 && serverCode == "REAUTH_REQUIRED" {
                throw AccountDeletionError.reauthRequired(error.localizedDescription)
            }
            if error.code == 409 && serverCode == "LAST_ADMIN" {
                throw AccountDeletionError.lastAdmin(error.localizedDescription)
            }
            throw AccountDeletionError.serverError(error.localizedDescription)
        }
    }

    func verifyEduOTP(email: String, code: String) async throws {
        guard SupabaseConfig.isConfigured else { return }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = try JSONSerialization.data(withJSONObject: [
            "edu_email": cleanEmail,
            "code": cleanCode
        ])
        guard let req = makeRequest(path: "/functions/v1/verify-edu-otp", method: "POST", body: body) else {
            throw NSError(domain: "SupabaseAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid verification endpoint URL."])
        }
        try await perform(req)
    }
}
