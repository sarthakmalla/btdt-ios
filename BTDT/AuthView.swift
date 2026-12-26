import SwiftUI
import AuthenticationServices
import CryptoKit
import LocalAuthentication
import PhotosUI

enum LegalDocument: String, Identifiable {
    case terms = "Terms of Service"
    case privacy = "Privacy Policy"
    var id: String { rawValue }
    var localizedTitle: String {
        switch self {
        case .terms:
            return String(localized: "auth.legal.terms_title", defaultValue: "Terms of Service")
        case .privacy:
            return String(localized: "auth.legal.privacy_title", defaultValue: "Privacy Policy")
        }
    }
    var webURL: URL {
        switch self {
        case .terms:
            return URL(string: "https://btdt.study/terms")!
        case .privacy:
            return URL(string: "https://btdt.study/privacy")!
        }
    }
    var webDisplayHostPath: String {
        switch self {
        case .terms: return "btdt.study/terms"
        case .privacy: return "btdt.study/privacy"
        }
    }
    var draftSummaryBody: String {
        switch self {
        case .terms:
            return String(
                localized: "auth.legal.terms_draft",
                defaultValue: "DRAFT SUMMARY — NOT FINAL LEGAL ADVICE. Subject to lawyer sign-off before public launch.\n\nBy creating a BTDT account, you agree to provide accurate academic details and follow the Safe Student Protocol (no sharing of personal phone numbers, emails, external links, or off-platform payments). Violation of safety or verification rules may result in account restriction.\n\nReview the full Terms of Service at btdt.study/terms."
            )
        case .privacy:
            return String(
                localized: "auth.legal.privacy_draft",
                defaultValue: "DRAFT SUMMARY — NOT FINAL LEGAL ADVICE. Subject to lawyer sign-off before public launch.\n\nData Collected: BTDT stores your account credentials, academic profile, mentor verification uploads (student ID images and .edu email verification status), bookings, Safe-Chat messages and attachments, peer group messages, reviews, kit tasks, and optional Apple Calendar busy intervals (event titles are never stored).\n\nRetention & Deletion: Mentor student ID uploads are flagged for purge 30 days after an approval or rejection decision. Disconnecting Apple Calendar immediately deletes stored busy slots. You can permanently delete your account and associated data in-app via Profile/Settings > Delete Account.\n\nAutomated Safety Moderation: Safe-Chat messages, chat image attachments (via short-lived 60-second signed URLs), booking notes/slot labels, and mentor reviews are screened for harmful content using OpenAI's Moderation API (omni-moderation-latest) as a safety sub-processor after server-side contact and profanity checks.\n\nReview the full Privacy Policy at btdt.study/privacy."
            )
        }
    }
}

struct LegalDocumentSheet: View {
    let doc: LegalDocument
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(String(localized: "auth.legal.draft_badge", defaultValue: "DRAFT — PENDING LAWYER SIGN-OFF"))
                        .font(.caption2.monospaced().weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)

                    Link(destination: doc.webURL) {
                        HStack(spacing: 8) {
                            Image(systemName: "safari")
                            Text(String(localized: "auth.legal.open_link", defaultValue: "Open \(doc.webDisplayHostPath)"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.surfaceBorder, lineWidth: 1)
                        )
                        .foregroundStyle(Color.crimzon)
                    }

                    Text(doc.draftSummaryBody)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(AltiqBackground())
            .navigationTitle(doc.localizedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { onDismiss() }
                        .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
    }
}

struct DeleteAccountSheet: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    var onAccountDeleted: (() -> Void)? = nil

    @State private var confirmationText = ""
    @State private var needsReauth = false
    @State private var reauthEmail = ""
    @State private var reauthPassword = ""
    @State private var appleReauthNonce: String? = nil
    @State private var isReauthenticating = false
    @State private var isDeleting = false
    @State private var errorMessage: String? = nil

    private var effectiveReauthEmail: String {
        let trimmed = reauthEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? store.userEmail.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }

    private var canSubmitDelete: Bool {
        confirmationText.trimmingCharacters(in: .whitespacesAndNewlines) == "DELETE" && !isDeleting && !isReauthenticating
    }

    private static func generateRawNonce(byteCount: Int = 32) -> String? {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            return nil
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    @MainActor
    private func verifyBiometricStepUp() async -> Bool {
        let context = LAContext()
        var authError: NSError?
        // When device biometrics/passcode are configured, require local step-up.
        // On passcode-less devices (e.g. simulator or unlocked test device), do not hard-block
        // GDPR/App Store account deletion; server-side interactive re-auth (amr <= 10 min)
        // remains the authoritative security boundary.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return true
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: String(
                    localized: "account.delete.biometric_reason",
                    defaultValue: "Confirm your identity to permanently delete your BTDT account."
                )
            )
            if !ok {
                errorMessage = String(localized: "account.delete.error.cancelled", defaultValue: "Identity confirmation is required to delete your account.")
            }
            return ok
        } catch {
            errorMessage = String(localized: "account.delete.error.cancelled", defaultValue: "Identity confirmation was cancelled.")
            return false
        }
    }

    @MainActor
    private func performDeletion(skipBiometric: Bool = false) async {
        guard canSubmitDelete else { return }
        errorMessage = nil
        if !skipBiometric {
            let verified = await verifyBiometricStepUp()
            guard verified else { return }
        }
        isDeleting = true
        defer { isDeleting = false }

        do {
            let deletedUid = SupabaseService.shared.currentUserId
            try await SupabaseService.shared.deleteAccount()
            dismiss()
            onAccountDeleted?()
            store.signOut(clearingUserId: deletedUid)
        } catch let err as SupabaseService.AccountDeletionError {
            switch err {
            case .reauthRequired(let msg):
                needsReauth = true
                errorMessage = msg
            case .lastAdmin(let msg), .serverError(let msg):
                errorMessage = msg
            case .accountMismatch, .deletionInProgress:
                errorMessage = err.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                        Text(String(localized: "account.delete.title", defaultValue: "Delete Account Permanently"))
                            .font(.headline)
                            .foregroundStyle(.red)
                    }

                    Text(String(
                        localized: "account.delete.warning",
                        defaultValue: "This permanently deletes your BTDT account, profile, student ID and avatar uploads, bookings, Safe-Chat messages and attachments, peer group messages, reviews, kit tasks, and synced calendar busy slots. This action cannot be undone."
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "account.delete.type_prompt", defaultValue: "Type DELETE to confirm"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("DELETE", text: $confirmationText)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.surfaceBorder, lineWidth: 1)
                            )
                    }

                    if needsReauth {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(localized: "account.delete.reauth_title", defaultValue: "Recent Sign-In Required"))
                                .font(.subheadline.weight(.semibold))
                            Text(String(
                                localized: "account.delete.reauth_body",
                                defaultValue: "For your security, verify your credentials before deleting your account. If you signed in with Google, sign out and sign back in, then retry within 10 minutes."
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            if store.userEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                TextField(String(localized: "auth.field.email", defaultValue: "Email"), text: $reauthEmail)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Color.surfaceBorder, lineWidth: 1)
                                    )
                            }

                            SecureField(String(localized: "auth.field.password", defaultValue: "Password"), text: $reauthPassword)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.surfaceBorder, lineWidth: 1)
                                )

                            Button {
                                Task {
                                    errorMessage = nil
                                    isReauthenticating = true
                                    do {
                                        try await SupabaseService.shared.reauthenticateWithPassword(
                                            email: effectiveReauthEmail,
                                            password: reauthPassword
                                        )
                                        reauthPassword = ""
                                        needsReauth = false
                                        isReauthenticating = false
                                        await performDeletion(skipBiometric: true)
                                    } catch {
                                        reauthPassword = ""
                                        isReauthenticating = false
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            } label: {
                                HStack {
                                    if isReauthenticating {
                                        ProgressView().tint(.white)
                                    } else {
                                        Text(String(localized: "account.delete.reauth_password_btn", defaultValue: "Verify Password & Delete"))
                                            .font(.subheadline.weight(.semibold))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.red.opacity((effectiveReauthEmail.isEmpty || reauthPassword.isEmpty) ? 0.45 : 1.0))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(effectiveReauthEmail.isEmpty || reauthPassword.isEmpty || isReauthenticating || !canSubmitDelete)

                            #if ENABLE_APPLE_SIGN_IN
                            SignInWithAppleButton(.continue) { request in
                                request.requestedScopes = [.email]
                                if let rawNonce = Self.generateRawNonce() {
                                    appleReauthNonce = rawNonce
                                    request.nonce = Self.sha256Hex(rawNonce)
                                } else {
                                    appleReauthNonce = nil
                                }
                            } onCompletion: { result in
                                let rawNonce = appleReauthNonce
                                appleReauthNonce = nil
                                switch result {
                                case .success(let auth):
                                    guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                                          let tokenData = cred.identityToken,
                                          let idToken = String(data: tokenData, encoding: .utf8),
                                          let rawNonce else {
                                        errorMessage = String(localized: "auth.error.apple_token", defaultValue: "Could not verify Apple identity token.")
                                        return
                                    }
                                    Task {
                                        errorMessage = nil
                                        isReauthenticating = true
                                        do {
                                            try await SupabaseService.shared.reauthenticateWithApple(idToken: idToken, rawNonce: rawNonce)
                                            needsReauth = false
                                            isReauthenticating = false
                                            await performDeletion(skipBiometric: true)
                                        } catch {
                                            isReauthenticating = false
                                            errorMessage = error.localizedDescription
                                        }
                                    }
                                case .failure(let err):
                                    if (err as? ASAuthorizationError)?.code != .canceled {
                                        errorMessage = err.localizedDescription
                                    }
                                }
                            }
                            .signInWithAppleButtonStyle(.black)
                            .frame(height: 44)
                            .clipShape(Capsule())
                            .disabled(isReauthenticating || !canSubmitDelete)
                            #endif
                        }
                        .padding(14)
                        .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button(role: .destructive) {
                        Task { await performDeletion() }
                    } label: {
                        HStack(spacing: 8) {
                            if isDeleting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "trash.fill")
                                Text(String(localized: "account.delete.confirm_button", defaultValue: "Delete My Account"))
                                    .font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.red.opacity(canSubmitDelete ? 1.0 : 0.35))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmitDelete)
                }
                .padding(20)
            }
            .background(AltiqBackground())
            .navigationTitle(String(localized: "account.delete.nav_title", defaultValue: "Delete Account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                        reauthPassword = ""
                        dismiss()
                    }
                        .foregroundStyle(.secondary)
                        .disabled(isDeleting)
                }
                .hideGlassBackground()
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
        .onDisappear {
            reauthPassword = ""
        }
        .task {
            if !store.userEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                reauthEmail = store.userEmail
            } else if let fetched = await SupabaseService.shared.fetchCurrentAuthEmail() {
                reauthEmail = fetched
            }
        }
    }
}

struct AuthView: View {
    @EnvironmentObject var store: BTDTStore
    @ObservedObject private var supabase = SupabaseService.shared
    enum AuthMode { case signIn, signUp }
    @State private var mode: AuthMode = .signIn
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var acceptedTerms = false
    @State private var activeLegalDoc: LegalDocument? = nil
    @State private var errorMessage: String? = nil
    @State private var infoMessage: String? = nil
    @State private var isSubmitting = false
    @State private var showForgotPassword = false
    @State private var resetEmail = ""

    private let allCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private func submitSignIn() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isValidEmail(trimmedEmail) {
            errorMessage = String(localized: "auth.error.invalid_email", defaultValue: "Enter a valid email address.")
            return
        }
        if password.isEmpty {
            errorMessage = String(localized: "auth.error.empty_password", defaultValue: "Enter your password.")
            return
        }
        errorMessage = nil
        infoMessage = nil
        supabase.passwordResetSuccessNotice = nil
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                if let profile = try await SupabaseService.shared.signIn(email: trimmedEmail, password: password) {
                    password = ""
                    confirmPassword = ""
                    store.applyRemoteProfile(profile)
                    let displayName = profile.full_name.isEmpty ? (store.userName.isEmpty ? "Student" : store.userName) : profile.full_name
                    store.completeAuth(name: displayName, email: trimmedEmail, admin: profile.role == "admin")
                } else {
                    password = ""
                    confirmPassword = ""
                    errorMessage = String(localized: "auth.error.sign_in_failed", defaultValue: "Sign-in failed. Please try again.")
                }
            } catch SupabaseService.AccountDeletionError.deletionInProgress {
                password = ""
                confirmPassword = ""
                store.userEmail = trimmedEmail
                store.isProfileLoaded = false
                store.profileLoadFailed = true
                store.isSignedIn = true
            } catch {
                password = ""
                confirmPassword = ""
                errorMessage = SupabaseService.userFacingAuthError(error, context: .signIn)
            }
        }
    }

    private func submitSignUp() {
        let fName = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lName = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)

        if fName.count < 2 || lName.count < 1 {
            errorMessage = String(localized: "auth.error.empty_name", defaultValue: "Enter your first and last name.")
            return
        }
        if !isValidEmail(trimmedEmail) {
            errorMessage = String(localized: "auth.error.invalid_email", defaultValue: "Enter a valid email address.")
            return
        }
        if password.count < 8 || password.rangeOfCharacter(from: .uppercaseLetters) == nil || password.rangeOfCharacter(from: .decimalDigits) == nil {
            errorMessage = String(localized: "auth.error.weak_password", defaultValue: "Password needs 8+ chars, 1 uppercase letter, and 1 number.")
            return
        }
        if password != confirmPassword {
            errorMessage = String(localized: "auth.error.password_mismatch", defaultValue: "Passwords do not match.")
            return
        }
        if !acceptedTerms {
            errorMessage = String(localized: "auth.error.accept_terms", defaultValue: "Please accept the Terms & Privacy Policy.")
            return
        }
        errorMessage = nil
        infoMessage = nil
        supabase.passwordResetSuccessNotice = nil
        isSubmitting = true
        let fullName = "\(fName) \(lName)"
        let chosenHome = store.homeCountry
        Task {
            defer { isSubmitting = false }
            do {
                try await SupabaseService.shared.signUp(email: trimmedEmail, password: password, fullName: fullName, homeCountry: chosenHome)
                store.studentOnboarded = false
                store.userRole = ""
                if SupabaseConfig.isConfigured && SupabaseService.shared.accessToken == nil {
                    infoMessage = String(localized: "auth.info.verification_sent", defaultValue: "Verification link sent to \(trimmedEmail). Confirm your email, then log in.")
                    password = ""
                    confirmPassword = ""
                    firstName = ""
                    lastName = ""
                    acceptedTerms = false
                    mode = .signIn
                } else {
                    password = ""
                    confirmPassword = ""
                    store.completeAuth(name: fullName, email: trimmedEmail)
                }
            } catch {
                password = ""
                confirmPassword = ""
                errorMessage = SupabaseService.userFacingAuthError(error, context: .signUp)
            }
        }
    }

    private var passwordStrength: Int {
        var score = 0
        if password.count >= 8 { score += 1 }
        if password.rangeOfCharacter(from: .uppercaseLetters) != nil { score += 1 }
        if password.rangeOfCharacter(from: .decimalDigits) != nil { score += 1 }
        if password.rangeOfCharacter(from: CharacterSet(charactersIn: "!@#$%^&*")) != nil { score += 1 }
        return score
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 20) {
                // Top Bar
                HStack {
                    if mode == .signUp {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                errorMessage = nil
                                infoMessage = nil
                                password = ""
                                confirmPassword = ""
                                mode = .signIn
                            }
                        } label: {
                            Image(systemName: "arrow.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(Color.cardSurface)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.surfaceBorder, lineWidth: 0.8))
                        }
                    } else {
                        BTDTLogoMark(size: 20)
                    }
                    Spacer()
                    Text(mode == .signIn ? String(localized: "auth.action.log_in", defaultValue: "Log in") : String(localized: "auth.action.sign_up", defaultValue: "Sign up"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Color.clear.frame(width: 36, height: 36)
                }
                .padding(.top, 8)

                if mode == .signIn {
                    ZStack {
                        Circle()
                            .fill(Color.crimzon.opacity(0.14))
                            .frame(width: 72, height: 72)
                            .blur(radius: 14)
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.cardSurface)
                            .frame(width: 58, height: 58)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.crimzon.opacity(0.32), lineWidth: 1))
                        BTDTLogoMark(size: 24)
                    }
                    .padding(.top, 4)

                    VStack(spacing: 6) {
                        Text(String(localized: "auth.welcome_back", defaultValue: "Welcome back!"))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text(String(localized: "auth.welcome_back_subtitle", defaultValue: "Log in and pick up your move right where you left off."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "envelope")
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "auth.field.email", defaultValue: "Email address"), text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.secondary)
                            Group {
                                if showPassword {
                                    TextField(String(localized: "auth.field.password", defaultValue: "Password"), text: $password)
                                } else {
                                    SecureField(String(localized: "auth.field.password", defaultValue: "Password"), text: $password)
                                }
                            }
                            .textContentType(.password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { submitSignIn() }
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack {
                            Spacer()
                            Button(String(localized: "auth.action.forgot_password", defaultValue: "Forgot password?")) {
                                password = ""
                                confirmPassword = ""
                                resetEmail = email
                                showForgotPassword = true
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.crimzon)
                        }
                        .padding(.horizontal, 6)
                    }
                } else {
                    VStack(spacing: 6) {
                        Text(String(localized: "auth.create_account", defaultValue: "Create account"))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text(String(localized: "auth.create_account_subtitle", defaultValue: "Connect with verified seniors from home already at campus."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)

                    VStack(spacing: 11) {
                        HStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "person")
                                    .foregroundStyle(.secondary)
                                TextField(String(localized: "auth.field.first_name", defaultValue: "First name"), text: $firstName)
                                    .textContentType(.givenName)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .background(Color.cardSurface)
                            .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                            .clipShape(Capsule())

                            TextField(String(localized: "auth.field.last_name", defaultValue: "Last name"), text: $lastName)
                                .textContentType(.familyName)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 13)
                                .background(Color.cardSurface)
                                .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                                .clipShape(Capsule())
                        }

                        HStack {
                            Image(systemName: "globe")
                                .foregroundStyle(.secondary)
                            Text(String(localized: "auth.field.from", defaultValue: "From"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker(String(localized: "auth.field.country", defaultValue: "Country"), selection: $store.homeCountry) {
                                ForEach(allCountries, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(Color.crimzon)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "envelope")
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "auth.field.email", defaultValue: "Email address"), text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.secondary)
                            Group {
                                if showPassword {
                                    TextField(String(localized: "auth.field.set_password", defaultValue: "Set password"), text: $password)
                                } else {
                                    SecureField(String(localized: "auth.field.set_password", defaultValue: "Set password"), text: $password)
                                }
                            }
                            .textContentType(.newPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        // 4-bar password strength indicator
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { idx in
                                Capsule()
                                    .fill(idx < passwordStrength ? Color.crimzon : Color.black.opacity(0.10))
                                    .frame(height: 3)
                            }
                            Text(passwordStrength >= 3 ? String(localized: "auth.password.strong", defaultValue: "Strong") : (password.isEmpty ? "" : String(localized: "auth.password.weak", defaultValue: "Weak")))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(passwordStrength >= 3 ? Color.crimzon : .secondary)
                        }
                        .padding(.horizontal, 6)

                        HStack(spacing: 10) {
                            Image(systemName: "lock.rotation")
                                .foregroundStyle(.secondary)
                            SecureField(String(localized: "auth.field.confirm_password", defaultValue: "Confirm password"), text: $confirmPassword)
                                .textContentType(.newPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { submitSignUp() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 5) {
                            Button {
                                acceptedTerms.toggle()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: acceptedTerms ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(acceptedTerms ? Color.crimzon : .secondary)
                                    Text(String(localized: "auth.terms.agree_prefix", defaultValue: "I agree to the"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                activeLegalDoc = .terms
                            } label: {
                                Text(String(localized: "auth.terms.short", defaultValue: "Terms"))
                                    .font(.caption.weight(.bold))
                                    .underline()
                                    .foregroundStyle(Color.crimzon)
                            }
                            .buttonStyle(.plain)

                            Text("&")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Button {
                                activeLegalDoc = .privacy
                            } label: {
                                Text(String(localized: "auth.legal.privacy_title", defaultValue: "Privacy Policy"))
                                    .font(.caption.weight(.bold))
                                    .underline()
                                    .foregroundStyle(Color.crimzon)
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }
                }

                if let resetNotice = supabase.passwordResetSuccessNotice {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(resetNotice)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                }

                if let info = infoMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "envelope.badge.fill")
                        Text(info)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                }

                if let err = errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(err)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }

                Button {
                    if mode == .signIn {
                        submitSignIn()
                    } else {
                        submitSignUp()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Text(mode == .signIn ? String(localized: "auth.action.log_in", defaultValue: "Log in") : String(localized: "auth.create_account", defaultValue: "Create account"))
                                .font(.headline)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.crimzon.opacity(isSubmitting ? 0.6 : 1.0))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .shadow(color: Color.crimzon.opacity(0.32), radius: 12, y: 5)
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)

                HStack(spacing: 10) {
                    Rectangle().fill(Color.surfaceBorder).frame(height: 0.8)
                    Text(String(localized: "auth.or_continue_with", defaultValue: "or continue with"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Rectangle().fill(Color.surfaceBorder).frame(height: 0.8)
                }

                HStack(spacing: 10) {
                    Button {
                        guard !isSubmitting else { return }
                        password = ""
                        confirmPassword = ""
                        isSubmitting = true
                        errorMessage = nil
                        Task {
                            defer { isSubmitting = false }
                            do {
                                if let profile = try await SupabaseService.shared.signInWithGoogle() {
                                    store.applyRemoteProfile(profile)
                                    let name = profile.full_name.isEmpty ? "Student" : profile.full_name
                                    store.completeAuth(name: name, email: profile.email ?? "", admin: profile.role == "admin")
                                }
                            } catch SupabaseService.AccountDeletionError.deletionInProgress {
                                store.isProfileLoaded = false
                                store.profileLoadFailed = true
                                store.isSignedIn = true
                            } catch {
                                let nsErr = error as NSError
                                if !(nsErr.domain == ASWebAuthenticationSessionError.errorDomain && nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue) {
                                    errorMessage = SupabaseService.userFacingAuthError(error, context: .oauthGoogle)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("G").font(.subheadline.bold()).foregroundStyle(Color.crimzon)
                            Text("Google").font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.cardSurface)
                        .foregroundStyle(.primary)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    #if ENABLE_APPLE_SIGN_IN
                    SignInWithAppleButton(.continue) { request in
                        password = ""
                        confirmPassword = ""
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        guard !isSubmitting else { return }
                        switch result {
                        case .success(let auth):
                            if let cred = auth.credential as? ASAuthorizationAppleIDCredential {
                                let fullName = [cred.fullName?.givenName, cred.fullName?.familyName]
                                    .compactMap { $0 }
                                    .joined(separator: " ")
                                let emailAddr = cred.email ?? "\(cred.user)@privaterelay.appleid.com"
                                guard SupabaseConfig.isConfigured else {
                                    errorMessage = String(localized: "auth.error.sign_in_failed", defaultValue: "Sign-in failed. Please try again.")
                                    return
                                }
                                guard let tokenData = cred.identityToken,
                                      let idToken = String(data: tokenData, encoding: .utf8),
                                      !idToken.isEmpty else {
                                    errorMessage = String(localized: "auth.error.apple_invalid_token", defaultValue: "Apple Sign-In did not return a valid identity token.")
                                    return
                                }
                                isSubmitting = true
                                errorMessage = nil
                                Task {
                                    defer { isSubmitting = false }
                                    do {
                                        if let profile = try await SupabaseService.shared.signInWithApple(idToken: idToken, fullName: fullName, email: emailAddr) {
                                            store.applyRemoteProfile(profile)
                                            let name = profile.full_name.isEmpty ? (fullName.isEmpty ? "Student" : fullName) : profile.full_name
                                            store.completeAuth(name: name, email: profile.email ?? "", admin: profile.role == "admin")
                                        } else {
                                            errorMessage = String(localized: "auth.error.sign_in_failed", defaultValue: "Sign-in failed. Please try again.")
                                        }
                                    } catch SupabaseService.AccountDeletionError.deletionInProgress {
                                        store.isProfileLoaded = false
                                        store.profileLoadFailed = true
                                        store.isSignedIn = true
                                    } catch {
                                        errorMessage = SupabaseService.userFacingAuthError(error, context: .oauthApple)
                                    }
                                }
                            }
                        case .failure(let err):
                            if (err as? ASAuthorizationError)?.code != .canceled {
                                errorMessage = SupabaseService.userFacingAuthError(err, context: .oauthApple)
                            }
                        }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 44)
                    .clipShape(Capsule())
                    .disabled(isSubmitting)
                    #endif
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        errorMessage = nil
                        infoMessage = nil
                        password = ""
                        confirmPassword = ""
                        mode = (mode == .signIn) ? .signUp : .signIn
                    }
                } label: {
                    if mode == .signIn {
                        Text(LocalizedStringKey("auth.switch_to_signup"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(LocalizedStringKey("auth.switch_to_login"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AltiqBackground())
        .sheet(isPresented: $showForgotPassword, onDismiss: {
            SupabaseService.shared.dismissPasswordReset()
        }) {
            ForgotPasswordOTPSheet(initialEmail: resetEmail) {
                showForgotPassword = false
            }
        }
        .sheet(item: $activeLegalDoc) { doc in
            LegalDocumentSheet(doc: doc) { activeLegalDoc = nil }
        }
        .onDisappear {
            password = ""
            confirmPassword = ""
        }
    }
}

struct ForgotPasswordOTPSheet: View {
    let initialEmail: String
    let onComplete: () -> Void

    @ObservedObject private var supabase = SupabaseService.shared

    private enum Step: Int {
        case enterEmail = 1
        case verifyCode = 2
        case setNewPassword = 3
    }

    @State private var step: Step = .enterEmail
    @State private var email: String = ""
    @State private var otpCode: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var showPassword: Bool = false
    @State private var isLoading: Bool = false
    @State private var isResending: Bool = false
    @State private var errorMessage: String? = nil
    @State private var infoMessage: String? = nil

    private var cleanEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var passwordStrength: Int {
        var score = 0
        if newPassword.count >= 8 { score += 1 }
        if newPassword.rangeOfCharacter(from: .uppercaseLetters) != nil { score += 1 }
        if newPassword.rangeOfCharacter(from: .decimalDigits) != nil { score += 1 }
        if newPassword.rangeOfCharacter(from: CharacterSet(charactersIn: "!@#$%^&*")) != nil { score += 1 }
        return score
    }

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private func sendResetCode(isResend: Bool = false) {
        let target = cleanEmail
        guard isValidEmail(target) else {
            errorMessage = String(localized: "auth.error.invalid_email", defaultValue: "Enter a valid email address.")
            infoMessage = nil
            return
        }
        guard !isLoading && !isResending else { return }
        errorMessage = nil
        infoMessage = nil
        if isResend {
            isResending = true
        } else {
            isLoading = true
        }
        Task {
            defer {
                isLoading = false
                isResending = false
            }
            do {
                try await supabase.resetPassword(email: target)
                otpCode = ""
                step = .verifyCode
                infoMessage = isResend
                    ? String(localized: "auth.reset.code_resent", defaultValue: "If an account exists for that email, a new 6-digit code has been sent.")
                    : String(localized: "auth.reset.code_sent", defaultValue: "If an account exists for that email, a 6-digit code has been sent.")
            } catch {
                errorMessage = SupabaseService.userFacingAuthError(error, context: .passwordResetRequest)
            }
        }
    }

    private func verifyCode() {
        let digits = otpCode.filter(\.isNumber)
        guard digits.count == 6 else {
            errorMessage = String(localized: "auth.reset.invalid_code", defaultValue: "Enter the 6-digit code from your email.")
            return
        }
        guard !isLoading else { return }
        errorMessage = nil
        infoMessage = nil
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await supabase.verifyPasswordResetOTP(email: cleanEmail, code: digits)
                step = .setNewPassword
            } catch {
                errorMessage = SupabaseService.userFacingAuthError(error, context: .passwordResetVerify)
            }
        }
    }

    private func updatePassword() {
        guard !isLoading else { return }
        if newPassword.count < 8 || newPassword.rangeOfCharacter(from: .uppercaseLetters) == nil || newPassword.rangeOfCharacter(from: .decimalDigits) == nil {
            errorMessage = String(localized: "auth.error.weak_password", defaultValue: "Password needs 8+ chars, 1 uppercase letter, and 1 number.")
            return
        }
        if newPassword != confirmPassword {
            errorMessage = String(localized: "auth.error.password_mismatch", defaultValue: "Passwords do not match.")
            return
        }
        errorMessage = nil
        infoMessage = nil
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await supabase.completePasswordReset(newPassword: newPassword)
                newPassword = ""
                confirmPassword = ""
                onComplete()
            } catch {
                newPassword = ""
                confirmPassword = ""
                errorMessage = SupabaseService.userFacingAuthError(error, context: .passwordResetComplete)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        ForEach(1...3, id: \.self) { idx in
                            Capsule()
                                .fill(idx <= step.rawValue ? Color.crimzon : Color.black.opacity(0.10))
                                .frame(height: 4)
                        }
                    }

                    switch step {
                    case .enterEmail:
                        Text(String(localized: "auth.reset.title", defaultValue: "Reset password"))
                            .font(.title3.bold())
                        Text(String(localized: "auth.reset.otp_subtitle", defaultValue: "Enter your account email and we will send you a 6-digit verification code."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextField(String(localized: "auth.field.email", defaultValue: "Email address"), text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.continue)
                            .onSubmit { sendResetCode() }
                            .padding(14)
                            .background(Color.cardSurface)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.9))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if let errorMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(errorMessage)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }

                        Button {
                            sendResetCode()
                        } label: {
                            HStack(spacing: 8) {
                                if isLoading {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(String(localized: "auth.reset.send_code_button", defaultValue: "Send Reset Code"))
                                        .font(.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon.opacity(isLoading ? 0.6 : 1.0))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)

                    case .verifyCode:
                        Text(String(localized: "auth.reset.verify_title", defaultValue: "Enter verification code"))
                            .font(.title3.bold())
                        Text(String(localized: "auth.reset.verify_subtitle", defaultValue: "Enter the 6-digit code sent to \(cleanEmail)."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextField("000000", text: $otpCode)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 26, weight: .bold, design: .monospaced))
                            .onChange(of: otpCode) { _, newValue in
                                let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                if filtered != newValue {
                                    otpCode = filtered
                                }
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 16)
                            .background(Color.cardSurface)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.9))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if let infoMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "envelope.badge.fill")
                                Text(infoMessage)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                        }

                        if let errorMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(errorMessage)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }

                        Button {
                            verifyCode()
                        } label: {
                            HStack(spacing: 8) {
                                if isLoading {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(String(localized: "auth.reset.verify_button", defaultValue: "Verify Code"))
                                        .font(.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon.opacity((isLoading || otpCode.count < 6) ? 0.55 : 1.0))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading || otpCode.count < 6)

                        HStack {
                            Button {
                                sendResetCode(isResend: true)
                            } label: {
                                if isResending {
                                    ProgressView().tint(Color.crimzon)
                                } else {
                                    Text(String(localized: "auth.reset.resend_code", defaultValue: "Resend code"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.crimzon)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoading || isResending)

                            Spacer()

                            Button {
                                supabase.dismissPasswordReset()
                                errorMessage = nil
                                infoMessage = nil
                                otpCode = ""
                                step = .enterEmail
                            } label: {
                                Text(String(localized: "auth.reset.change_email", defaultValue: "Change email"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoading)
                        }
                        .padding(.horizontal, 4)

                    case .setNewPassword:
                        Text(String(localized: "auth.reset.set_new_title", defaultValue: "Set a new password"))
                            .font(.title3.bold())
                        Text(String(localized: "auth.reset.set_new_subtitle", defaultValue: "Choose a strong password for your BTDT account."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.secondary)
                            Group {
                                if showPassword {
                                    TextField(String(localized: "auth.field.new_password", defaultValue: "New password"), text: $newPassword)
                                } else {
                                    SecureField(String(localized: "auth.field.new_password", defaultValue: "New password"), text: $newPassword)
                                }
                            }
                            .textContentType(.newPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { idx in
                                Capsule()
                                    .fill(idx < passwordStrength ? Color.crimzon : Color.black.opacity(0.10))
                                    .frame(height: 3)
                            }
                            Text(passwordStrength >= 3 ? String(localized: "auth.password.strong", defaultValue: "Strong") : (newPassword.isEmpty ? "" : String(localized: "auth.password.weak", defaultValue: "Weak")))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(passwordStrength >= 3 ? Color.crimzon : .secondary)
                        }
                        .padding(.horizontal, 6)

                        HStack(spacing: 10) {
                            Image(systemName: "lock.rotation")
                                .foregroundStyle(.secondary)
                            SecureField(String(localized: "auth.field.confirm_new_password", defaultValue: "Confirm new password"), text: $confirmPassword)
                                .textContentType(.newPassword)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit { updatePassword() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        if let errorMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(errorMessage)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }

                        Button {
                            updatePassword()
                        } label: {
                            HStack(spacing: 8) {
                                if isLoading {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(String(localized: "auth.reset.update_button", defaultValue: "Update Password"))
                                        .font(.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon.opacity(isLoading ? 0.6 : 1.0))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)

                        if supabase.recoveryAccessToken == nil {
                            Button {
                                errorMessage = nil
                                infoMessage = nil
                                newPassword = ""
                                confirmPassword = ""
                                step = .enterEmail
                            } label: {
                                Text(String(localized: "auth.reset.request_new_code", defaultValue: "Request a new code"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.crimzon)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AltiqBackground())
            .navigationTitle(String(localized: "auth.reset.nav_title", defaultValue: "Reset Password"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                        newPassword = ""
                        confirmPassword = ""
                        otpCode = ""
                        supabase.dismissPasswordReset()
                        onComplete()
                    }
                    .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .onAppear {
                if email.isEmpty {
                    email = initialEmail
                }
            }
            .onDisappear {
                newPassword = ""
                confirmPassword = ""
                otpCode = ""
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
    }
}

struct PasswordResetSheet: View {
    @EnvironmentObject var store: BTDTStore
    @ObservedObject private var supabase = SupabaseService.shared
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var isUpdating = false
    @State private var submitError: String? = nil
    @State private var resendEmail = ""
    @State private var resendStatus: String? = nil
    @State private var resendSucceeded = false
    @State private var isResending = false
    @State private var resendOtpCode = ""
    @State private var isVerifyingCode = false

    private var passwordStrength: Int {
        var score = 0
        if newPassword.count >= 8 { score += 1 }
        if newPassword.rangeOfCharacter(from: .uppercaseLetters) != nil { score += 1 }
        if newPassword.rangeOfCharacter(from: .decimalDigits) != nil { score += 1 }
        if newPassword.rangeOfCharacter(from: CharacterSet(charactersIn: "!@#$%^&*")) != nil { score += 1 }
        return score
    }

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private func submitNewPassword() {
        guard !isUpdating else { return }
        if newPassword.count < 8 || newPassword.rangeOfCharacter(from: .uppercaseLetters) == nil || newPassword.rangeOfCharacter(from: .decimalDigits) == nil {
            submitError = String(localized: "auth.error.weak_password", defaultValue: "Password needs 8+ chars, 1 uppercase letter, and 1 number.")
            return
        }
        if newPassword != confirmPassword {
            submitError = String(localized: "auth.error.password_mismatch", defaultValue: "Passwords do not match.")
            return
        }
        submitError = nil
        isUpdating = true
        Task {
            defer { isUpdating = false }
            do {
                try await supabase.completePasswordReset(newPassword: newPassword)
                newPassword = ""
                confirmPassword = ""
                let notice = supabase.passwordResetSuccessNotice
                store.signOut()
                supabase.passwordResetSuccessNotice = notice
            } catch {
                newPassword = ""
                confirmPassword = ""
                submitError = SupabaseService.userFacingAuthError(error, context: .passwordResetComplete)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if supabase.isExchangingRecoveryToken {
                        HStack(spacing: 10) {
                            ProgressView().tint(Color.crimzon)
                            Text(String(localized: "auth.reset.verifying", defaultValue: "Verifying password reset link..."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 12)
                    } else if supabase.recoveryAccessToken != nil {
                        Text(String(localized: "auth.reset.set_new_title", defaultValue: "Set a new password"))
                            .font(.title3.bold())
                        Text(String(localized: "auth.reset.set_new_subtitle", defaultValue: "Choose a strong password for your BTDT account."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.secondary)
                            Group {
                                if showPassword {
                                    TextField(String(localized: "auth.field.new_password", defaultValue: "New password"), text: $newPassword)
                                } else {
                                    SecureField(String(localized: "auth.field.new_password", defaultValue: "New password"), text: $newPassword)
                                }
                            }
                            .textContentType(.newPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { idx in
                                Capsule()
                                    .fill(idx < passwordStrength ? Color.crimzon : Color.black.opacity(0.10))
                                    .frame(height: 3)
                            }
                            Text(passwordStrength >= 3 ? String(localized: "auth.password.strong", defaultValue: "Strong") : (newPassword.isEmpty ? "" : String(localized: "auth.password.weak", defaultValue: "Weak")))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(passwordStrength >= 3 ? Color.crimzon : .secondary)
                        }
                        .padding(.horizontal, 6)

                        HStack(spacing: 10) {
                            Image(systemName: "lock.rotation")
                                .foregroundStyle(.secondary)
                            SecureField(String(localized: "auth.field.confirm_new_password", defaultValue: "Confirm new password"), text: $confirmPassword)
                                .textContentType(.newPassword)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit { submitNewPassword() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface)
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .clipShape(Capsule())

                        if let submitError {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(submitError)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }

                        Button {
                            submitNewPassword()
                        } label: {
                            HStack(spacing: 8) {
                                if isUpdating {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(String(localized: "auth.reset.update_button", defaultValue: "Update Password"))
                                        .font(.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon.opacity(isUpdating ? 0.6 : 1.0))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isUpdating)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(String(localized: "auth.reset.expired_title", defaultValue: "Reset Link Expired or Invalid"))
                                .font(.title3.bold())
                        }
                        Text(supabase.recoveryError ?? String(localized: "auth.reset.expired_subtitle", defaultValue: "This password reset session has expired or was already used. Enter your email to receive a new 6-digit reset code."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextField(String(localized: "auth.field.account_email", defaultValue: "Account email address"), text: $resendEmail)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))

                        if let resendStatus {
                            Text(resendStatus)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(resendSucceeded ? .green : .red)
                        }

                        Button {
                            let target = resendEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard isValidEmail(target) else {
                                resendSucceeded = false
                                resendStatus = String(localized: "auth.error.invalid_email", defaultValue: "Enter a valid email address.")
                                return
                            }
                            guard !isResending else { return }
                            isResending = true
                            resendStatus = nil
                            resendSucceeded = false
                            Task {
                                defer { isResending = false }
                                do {
                                    try await supabase.resetPassword(email: target)
                                    resendOtpCode = ""
                                    resendSucceeded = true
                                    resendStatus = String(localized: "auth.reset.code_resent", defaultValue: "If an account exists for that email, a new 6-digit code has been sent.")
                                } catch {
                                    resendSucceeded = false
                                    resendStatus = SupabaseService.userFacingAuthError(error, context: .passwordResetRequest)
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if isResending {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(String(localized: "auth.reset.send_new_code_button", defaultValue: "Send New Reset Code"))
                                        .font(.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon.opacity(isResending ? 0.6 : 1.0))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isResending || isVerifyingCode)

                        if resendSucceeded {
                            TextField(String(localized: "auth.reset.code_placeholder", defaultValue: "6-digit code"), text: $resendOtpCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .onChange(of: resendOtpCode) { _, newValue in
                                    let digits = String(newValue.filter(\.isNumber).prefix(6))
                                    if digits != newValue { resendOtpCode = digits }
                                }
                                .padding(14)
                                .background(Color.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))

                            Button {
                                let target = resendEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                let digits = resendOtpCode.filter(\.isNumber)
                                guard digits.count == 6 else {
                                    resendSucceeded = true
                                    resendStatus = String(localized: "auth.reset.invalid_code", defaultValue: "Enter the 6-digit code from your email.")
                                    return
                                }
                                guard !isVerifyingCode else { return }
                                isVerifyingCode = true
                                resendStatus = nil
                                Task {
                                    defer { isVerifyingCode = false }
                                    do {
                                        try await supabase.verifyPasswordResetOTP(email: target, code: digits)
                                        resendOtpCode = ""
                                    } catch {
                                        resendStatus = SupabaseService.userFacingAuthError(error, context: .passwordResetVerify)
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isVerifyingCode {
                                        ProgressView().tint(.white)
                                    } else {
                                        Text(String(localized: "auth.reset.verify_code_button", defaultValue: "Verify Code"))
                                            .font(.headline)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.crimzon.opacity(isVerifyingCode ? 0.6 : 1.0))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isVerifyingCode || resendOtpCode.filter(\.isNumber).count != 6)
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AltiqBackground())
            .navigationTitle(String(localized: "auth.reset.nav_title", defaultValue: "Reset Password"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                        newPassword = ""
                        confirmPassword = ""
                        supabase.dismissPasswordReset()
                    }
                        .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .onAppear {
                if resendEmail.isEmpty, !store.userEmail.isEmpty {
                    resendEmail = store.userEmail
                }
            }
            .onDisappear {
                newPassword = ""
                confirmPassword = ""
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
    }
}

struct EmailConfirmationErrorSheet: View {
    @EnvironmentObject var store: BTDTStore
    @ObservedObject private var supabase = SupabaseService.shared
    @State private var resendEmail = ""
    @State private var resendStatus: String? = nil
    @State private var resendSucceeded = false
    @State private var isResending = false
    @State private var resendOtpCode = ""
    @State private var isVerifyingCode = false

    private func isValidEmail(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = trimmed.firstIndex(of: "@") else { return false }
        let afterAt = trimmed[trimmed.index(after: at)...]
        return !trimmed.hasPrefix("@") && afterAt.contains(".") && !trimmed.contains(" ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(String(localized: "auth.confirm.expired_title", defaultValue: "Confirmation Link Expired or Invalid"))
                            .font(.title3.bold())
                    }

                    Text(supabase.emailConfirmationError ?? String(localized: "auth.confirm.expired_subtitle", defaultValue: "This confirmation link has expired or was already used. Enter your email to receive a new link."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    TextField(String(localized: "auth.field.account_email", defaultValue: "Account email address"), text: $resendEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))

                    if let resendStatus {
                        Text(resendStatus)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(resendSucceeded ? .green : .red)
                    }

                    Button {
                        let target = resendEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard isValidEmail(target) else {
                            resendSucceeded = false
                            resendStatus = String(localized: "auth.error.invalid_email", defaultValue: "Enter a valid email address.")
                            return
                        }
                        guard !isResending else { return }
                        isResending = true
                        resendStatus = nil
                        resendSucceeded = false
                        Task {
                            defer { isResending = false }
                            do {
                                try await supabase.resendConfirmationEmail(email: target)
                                resendSucceeded = true
                                resendStatus = String(localized: "auth.confirm.new_email_sent", defaultValue: "If an account exists for that email, a new confirmation email has been sent.")
                            } catch {
                                resendSucceeded = false
                                resendStatus = SupabaseService.userFacingAuthError(error, context: .resendConfirmation)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isResending {
                                ProgressView().tint(.white)
                            } else {
                                Text(String(localized: "auth.confirm.resend_button", defaultValue: "Resend Confirmation Email"))
                                    .font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.crimzon.opacity(isResending ? 0.6 : 1.0))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isResending)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AltiqBackground())
            .navigationTitle(String(localized: "auth.confirm.nav_title", defaultValue: "Verify Email"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.close", defaultValue: "Close")) { supabase.dismissEmailConfirmationError() }
                        .foregroundStyle(Color.crimzon)
                }
                .hideGlassBackground()
            }
            .onAppear {
                if resendEmail.isEmpty, !store.userEmail.isEmpty {
                    resendEmail = store.userEmail
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.light)
    }
}

struct RoleGateView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var isSavingRole = false
    @State private var roleError: String? = nil
    @State private var showDeleteAccountSheet = false

    private func pickRole(_ role: String) {
        guard !isSavingRole else { return }
        isSavingRole = true
        roleError = nil
        Task {
            defer { isSavingRole = false }
            do {
                try await store.selectRole(role)
            } catch {
                roleError = error.localizedDescription
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    BTDTLogoMark(size: 20)
                    Text(String(localized: "role_gate.title", defaultValue: "Choose Your Workspace"))
                        .font(.headline)
                    Spacer()
                    Button(String(localized: "common.sign_out", defaultValue: "Sign Out")) { store.signOut() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Button(String(localized: "account.delete.action", defaultValue: "Delete"), role: .destructive) {
                        showDeleteAccountSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                .padding(.top, 12)
                .sheet(isPresented: $showDeleteAccountSheet) {
                    DeleteAccountSheet()
                        .environmentObject(store)
                }

                Text(String(localized: "role_gate.prompt", defaultValue: "Are you an incoming international student, or a BTDT mentor?"))
                    .font(.title2.bold())

                if let roleError {
                    Text(roleError)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Button {
                    pickRole("student")
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(String(localized: "role_gate.student_badge", defaultValue: "INCOMING STUDENT"))
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.crimzon)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(Color.crimzon)
                        }
                        Text(String(localized: "role_gate.student_title", defaultValue: "I am moving abroad to study"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(String(localized: "role_gate.student_subtitle", defaultValue: "Match with verified seniors from \(store.homeCountry) at \(store.targetUniversity)."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.crimzon.opacity(0.45), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isSavingRole)
                .opacity(isSavingRole ? 0.6 : 1.0)

                Button {
                    pickRole("mentor")
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(String(localized: "role_gate.mentor_badge", defaultValue: "MENTOR"))
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.07))
                                .foregroundStyle(.primary)
                                .clipShape(Capsule())
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                        }
                        Text(String(localized: "role_gate.mentor_title", defaultValue: "Been There, Done That Mentor"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(String(localized: "role_gate.mentor_subtitle", defaultValue: "Upload your Student ID for manual Admin review to guide incoming students."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.surfaceBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isSavingRole)
                .opacity(isSavingRole ? 0.6 : 1.0)
            }
            .padding()
        }
        .background(AltiqBackground())
    }

}

struct MentorVerifyView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var eduEmail = ""
    @State private var languageInput = ""
    @State private var idUploaded = false
    @State private var selectedIDPhoto: PhotosPickerItem? = nil
    @State private var isUploadingID = false
    @State private var isSubmitting = false
    @State private var acceptedPolicy = false
    @State private var errorMsg: String? = nil
    @State private var showDeleteAccountSheet = false

    private let homeCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()
    private var universities: [String] { UniversityCatalog.all.map(\.name) }
    private let allLanguages = ["English", "German", "Hindi", "Mandarin", "Spanish", "French", "Portuguese", "Turkish", "Italian", "Arabic", "Korean", "Japanese", "Polish", "Dutch", "Vietnamese"]

    private var languageSuggestions: [String] {
        let q = languageInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return allLanguages.filter { $0.localizedCaseInsensitiveContains(q) && !store.mentorLanguages.contains($0) }
    }

    private func addLanguage(_ lang: String) {
        let clean = lang.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.mentorLanguages.insert(clean.capitalized)
        languageInput = ""
    }

    /// Institutional domains for UniversityCatalog schools that do not use .edu / .ac.<cc> suffixes.
    /// Add new university domains here (subdomains such as student.tum.de or mail.utoronto.ca are matched automatically).
    static let academicInstitutionDomains: Set<String> = [
        // Germany
        "tum.de", "mytum.de", "lmu.de", "rwth-aachen.de",
        // Switzerland
        "ethz.ch", "eth.ch", "epfl.ch",
        // Canada
        "utoronto.ca", "mcgill.ca", "ubc.ca",
        // Netherlands
        "tudelft.nl", "uva.nl",
        // Italy, Ireland, Belgium
        "unibo.it", "tcd.ie", "kuleuven.be"
    ]

    static func isAcademicEmail(_ email: String) -> Bool {
        let lower = email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.contains(where: \.isWhitespace) else { return false }
        let parts = lower.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = String(parts[1])
        guard !local.isEmpty,
              !domain.isEmpty,
              domain.contains("."),
              !domain.hasPrefix("."),
              !domain.hasSuffix("."),
              !domain.contains("..") else {
            return false
        }
        // Standard academic TLDs: *.edu, *.edu.<cc>, *.ac.<cc>
        if domain.range(of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:edu(?:\.[a-z]{2})?|ac\.[a-z]{2})$"#, options: .regularExpression) != nil {
            return true
        }
        // Explicit UniversityCatalog allowlist (exact domain or subdomain)
        return academicInstitutionDomains.contains { allowed in
            domain == allowed || domain.hasSuffix("." + allowed)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button(String(localized: "common.back_arrow", defaultValue: "← Back")) { store.userRole = "" }
                        .foregroundStyle(Color.crimzon)
                    Spacer()
                    Text(String(localized: "mentor_verify.badge", defaultValue: "MENTOR VERIFICATION"))
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(Color.crimzon)
                    Spacer()
                    Button(String(localized: "common.sign_out", defaultValue: "Sign Out")) { store.signOut() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Button(String(localized: "account.delete.action", defaultValue: "Delete"), role: .destructive) {
                        showDeleteAccountSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                .padding(.top, 12)
                .sheet(isPresented: $showDeleteAccountSheet) {
                    DeleteAccountSheet()
                        .environmentObject(store)
                }

                Text(String(localized: "mentor_verify.title", defaultValue: "Verify your campus status"))
                    .font(.title2.bold())
                Text(String(localized: "mentor_verify.subtitle", defaultValue: "Only enrolled seniors and alumni can mentor incoming students on BTDT."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "mentor_verify.section.college", defaultValue: "COLLEGE / HOST UNIVERSITY & HOME COUNTRY"))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        HStack {
                            Text(String(localized: "mentor_verify.field.home_country", defaultValue: "Home Country"))
                            Spacer()
                            Picker(String(localized: "mentor_verify.field.home_country", defaultValue: "Home Country"), selection: $store.mentorHomeCountry) {
                                ForEach(homeCountries, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(.crimzon)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        Divider()
                        HStack {
                            Text(String(localized: "mentor_verify.field.host_university", defaultValue: "Host University"))
                            Spacer()
                            Picker(String(localized: "mentor_verify.field.host_university", defaultValue: "Host University"), selection: $store.mentorUniversity) {
                                ForEach(universities, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(.crimzon)
                            .onChange(of: store.mentorUniversity) { _, newUni in
                                if let match = UniversityCatalog.all.first(where: { $0.name == newUni }) {
                                    store.mentorHostCountry = match.country
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "mentor_verify.section.languages", defaultValue: "LANGUAGES YOU KNOW"))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField(String(localized: "mentor_verify.field.language_placeholder", defaultValue: "Type a language (e.g. German)"), text: $languageInput)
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
                                HStack(spacing: 6) {
                                    ForEach(languageSuggestions, id: \.self) { suggestion in
                                        Button("+ \(suggestion)") { addLanguage(suggestion) }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(Color.crimzon.opacity(0.22))
                                            .foregroundStyle(Color.crimzon)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(store.mentorLanguages).sorted(), id: \.self) { lang in
                                    HStack(spacing: 4) {
                                        Text(lang).font(.caption.weight(.semibold))
                                        Button { store.mentorLanguages.remove(lang) } label: {
                                            Image(systemName: "xmark.circle.fill").font(.caption2)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "mentor_verify.section.degree", defaultValue: "DEGREE / PROGRAM & ABOUT YOU"))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    VStack(spacing: 10) {
                        TextField(String(localized: "mentor_verify.field.degree_placeholder", defaultValue: "e.g. M.Sc. Computer Science · Class of 2026"), text: $store.mentorDegree)
                            .padding(14)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        TextField(String(localized: "mentor_verify.field.bio_placeholder", defaultValue: "Short bio (how you can help incoming students...)"), text: $store.mentorBio, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(14)
                            .background(Color.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "mentor_verify.section.uni_email", defaultValue: "UNIVERSITY EMAIL (OPTIONAL IF USING STUDENT ID)"))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    TextField(String(localized: "mentor_verify.field.uni_email_placeholder", defaultValue: "e.g. aarav@tum.de"), text: $eduEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    let trimmedEdu = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedEdu.isEmpty && !Self.isAcademicEmail(trimmedEdu) {
                        Text(String(localized: "mentor_verify.warning.domain_not_listed", defaultValue: "Domain not on our academic list — you can still continue using your Student ID for Admin review."))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                PhotosPicker(selection: $selectedIDPhoto, matching: .images) {
                    VStack(spacing: 8) {
                        if isUploadingID {
                            ProgressView().tint(Color.crimzon)
                        } else {
                            Image(systemName: idUploaded ? "checkmark.seal.fill" : "camera.viewfinder")
                                .font(.largeTitle)
                                .foregroundStyle(idUploaded ? .green : Color.crimzon)
                        }
                        Text(isUploadingID
                             ? String(localized: "mentor_verify.id.uploading", defaultValue: "Uploading Student ID...")
                             : (idUploaded
                                ? String(localized: "mentor_verify.id.uploaded", defaultValue: "Student ID uploaded for review")
                                : String(localized: "mentor_verify.id.tap_upload", defaultValue: "Tap to upload Student ID or enrollment doc")))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(idUploaded ? Color.green : Color.crimzon.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: idUploaded ? [] : [6]))
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .onChange(of: selectedIDPhoto) { _, newItem in
                    guard let newItem else { return }
                    isUploadingID = true
                    Task {
                        defer {
                            selectedIDPhoto = nil
                            isUploadingID = false
                        }
                        do {
                            if let data = try await newItem.loadTransferable(type: Data.self) {
                                if SupabaseConfig.isConfigured {
                                    if let uploadedUrl = try await SupabaseService.shared.uploadStudentID(imageData: data) {
                                        store.studentIdUrl = uploadedUrl
                                        idUploaded = true
                                        errorMsg = nil
                                    } else {
                                        errorMsg = String(localized: "mentor_verify.error.id_upload_failed", defaultValue: "Could not upload Student ID. Please try again.")
                                    }
                                } else {
                                    idUploaded = true
                                    errorMsg = nil
                                }
                            }
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                    }
                }

                Toggle(isOn: $acceptedPolicy) {
                    Text(String(localized: "mentor_verify.safe_protocol", defaultValue: "I agree to the Safe Student Protocol (no off-platform phone numbers, WhatsApp, or private payments)."))
                        .font(.caption)
                }
                .tint(.crimzon)

                if let err = errorMsg {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Button {
                    if store.mentorDegree.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        errorMsg = String(localized: "mentor_verify.error.empty_degree", defaultValue: "Enter your degree or study program.")
                        return
                    }
                    if store.mentorLanguages.isEmpty {
                        errorMsg = String(localized: "mentor_verify.error.empty_languages", defaultValue: "Add at least one language you speak.")
                        return
                    }
                    if isUploadingID {
                        errorMsg = String(localized: "mentor_verify.error.wait_upload", defaultValue: "Please wait for Student ID upload to finish.")
                        return
                    }
                    if !idUploaded {
                        errorMsg = String(localized: "mentor_verify.error.missing_id", defaultValue: "Please attach your Student ID or enrollment document.")
                        return
                    }
                    if !acceptedPolicy {
                        errorMsg = String(localized: "mentor_verify.error.accept_protocol", defaultValue: "You must accept the Safe Student Protocol to continue.")
                        return
                    }
                    errorMsg = nil
                    isSubmitting = true
                    Task {
                        defer { isSubmitting = false }
                        do {
                            try await store.syncMentorOnboardingToSupabase()
                            store.accountStatus = "pending"
                            store.mentorOnboarded = false
                            guard let me = try await SupabaseService.shared.fetchMyProfile() else {
                                errorMsg = String(localized: "mentor_verify.error.profile_refresh_failed", defaultValue: "Could not verify your mentor profile status. Please try again.")
                                return
                            }
                            store.applyRemoteProfile(me)
                            store.safeProtocolAccepted = true
                            if me.role == "mentor" {
                                store.mentorOnboarded = true
                            }
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        if isSubmitting { ProgressView().tint(.white) }
                        Text(isSubmitting ? String(localized: "mentor_verify.saving", defaultValue: "Saving Mentor Profile...") : String(localized: "mentor_verify.enter_studio", defaultValue: "Enter Mentor Studio →"))
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isUploadingID || isSubmitting)
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AltiqBackground())
        .onAppear {
            if eduEmail.isEmpty, !store.mentorEduEmail.isEmpty {
                eduEmail = store.mentorEduEmail
            }
            if !(store.studentIdUrl ?? "").isEmpty {
                idUploaded = true
            }
            if let match = UniversityCatalog.all.first(where: { $0.name == store.mentorUniversity }) {
                store.mentorHostCountry = match.country
            }
        }
        .onChange(of: store.studentIdUrl) { _, newUrl in
            if !(newUrl ?? "").isEmpty {
                idUploaded = true
            }
        }
    }
}

struct StudentOnboardingView: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    var isEditingProfile: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var draftHome = "India"
    @State private var draftCountry = "Germany"
    @State private var draftUni = "TU Munich"
    @State private var draftUndecided = false
    @State private var draftStage = "Applying"
    @State private var draftBio = ""
    @State private var isSaving = false
    @State private var saveError: String? = nil
    @State private var showDeleteAccountSheet = false
    @State private var activeLegalDoc: LegalDocument? = nil

    private let homeCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()
    private var stages: [(String, String, String)] {
        [
            ("Offer Letter Received", String(localized: "onboarding.stage.offer_letter", defaultValue: "Offer Letter"), "checkmark.seal.fill"),
            ("Applying", String(localized: "onboarding.stage.applying", defaultValue: "Applying"), "doc.text.fill"),
            ("Just Exploring", String(localized: "onboarding.stage.exploring", defaultValue: "Exploring"), "sparkles")
        ]
    }

    private func localizedStageLabel(for rawValue: String) -> String {
        switch rawValue {
        case "Offer Letter Received":
            return String(localized: "onboarding.stage.offer_letter_full", defaultValue: "Offer Letter Received")
        case "Applying":
            return String(localized: "onboarding.stage.applying", defaultValue: "Applying")
        case "Just Exploring":
            return String(localized: "onboarding.stage.exploring_full", defaultValue: "Just Exploring")
        default:
            return rawValue
        }
    }

    private var unisInCountry: [UniversityOption] {
        UniversityCatalog.universities(in: draftCountry)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Top Bar
                HStack {
                    if !isEditingProfile {
                        Button {
                            store.userRole = ""
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text(String(localized: "common.back", defaultValue: "Back"))
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(isEditingProfile ? String(localized: "onboarding.badge.profile", defaultValue: "MY PROFILE") : String(localized: "onboarding.badge.onboarding", defaultValue: "ONBOARDING"))
                        .font(.caption2.monospaced().weight(.bold))
                        .tracking(1.2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.crimzon.opacity(0.18))
                        .foregroundStyle(Color.crimzon)
                        .clipShape(Capsule())
                }
                .padding(.top, 6)

                // Profile & About Me Card (at top, matching Mentor Profile)
                let studentLocalPhoto = store.studentPhotoData
                let studentRemoteAvatar = store.avatarUrl
                let studentInitial = String((store.userName.isEmpty ? "S" : store.userName).prefix(1)).uppercased()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                if let data = studentLocalPhoto, let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 56, height: 56)
                                        .clipShape(Circle())
                                } else if let url = SupabaseService.validatedAvatarURL(studentRemoteAvatar) {
                                    AsyncImage(url: url) { phase in
                                        if let img = phase.image {
                                            img.resizable().scaledToFill()
                                        } else {
                                            Circle().fill(Color.crimzon.opacity(0.22))
                                        }
                                    }
                                    .frame(width: 56, height: 56)
                                    .clipShape(Circle())
                                } else {
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.22))
                                        .frame(width: 56, height: 56)
                                        .overlay(
                                            Text(studentInitial)
                                                .font(.title3.bold())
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
                                            saveError = String(localized: "onboarding.error.photo_upload_failed", defaultValue: "Could not upload profile photo. Please try again.")
                                            return
                                        }
                                        store.saveStudentPhoto(compressed)
                                        saveError = nil
                                    }
                                } catch {
                                    saveError = String(localized: "onboarding.error.photo_upload_detail", defaultValue: "Photo upload failed: \(error.localizedDescription)")
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.userName.isEmpty ? String(localized: "role.student", defaultValue: "Student") : store.userName)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(localizedStageLabel(for: draftStage))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        Spacer()
                    }

                    Divider().overlay(Color.surfaceBorder)

                    TextField(String(localized: "onboarding.field.bio_placeholder", defaultValue: "About you (e.g. M.Sc. CS, Fall 2026 — looking for dorm & visa tips...)"), text: $draftBio, axis: .vertical)
                        .font(.subheadline)
                        .lineLimit(2...4)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))

                // Route Glass Card
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "onboarding.label.from", defaultValue: "FROM"))
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                            Menu {
                                ForEach(homeCountries, id: \.self) { country in
                                    Button(country) { draftHome = country }
                                }
                            } label: {
                                HStack {
                                    Text(draftHome)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(Color.black.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.crimzon)
                            .padding(.top, 28)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "onboarding.label.planning_to_go", defaultValue: "PLANNING TO GO"))
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                            Menu {
                                ForEach(UniversityCatalog.countries, id: \.self) { country in
                                    Button(country) {
                                        draftCountry = country
                                        if let first = UniversityCatalog.universities(in: country).first {
                                            draftUni = first.name
                                        }
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(draftCountry)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(Color.black.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }

                    Divider().overlay(Color.surfaceBorder)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "onboarding.label.university", defaultValue: "UNIVERSITY"))
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                            if draftUndecided {
                                Text(String(localized: "onboarding.undecided_exploring", defaultValue: "Undecided · Exploring \(draftCountry)"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            } else {
                                Menu {
                                    ForEach(unisInCountry) { uni in
                                        Button(uni.name) { draftUni = uni.name }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(draftUni)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(Color.crimzon)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.caption2)
                                            .foregroundStyle(Color.crimzon)
                                    }
                                }
                            }
                        }
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                draftUndecided.toggle()
                                if !draftUndecided && (draftUni.isEmpty || draftUni.hasPrefix("Undecided")) {
                                    draftUni = unisInCountry.first?.name ?? ""
                                }
                            }
                        } label: {
                            Text(draftUndecided ? String(localized: "onboarding.action.pick_uni", defaultValue: "Pick Uni") : String(localized: "onboarding.action.undecided", defaultValue: "Undecided"))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(draftUndecided ? Color.crimzon.opacity(0.16) : Color.black.opacity(0.06))
                                .foregroundStyle(draftUndecided ? Color.crimzon : .secondary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.8))

                // Stage Horizontal Pills
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "onboarding.label.current_stage", defaultValue: "CURRENT STAGE"))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(stages, id: \.0) { value, label, icon in
                            let selected = draftStage == value
                            Button {
                                withAnimation(.spring(response: 0.25)) {
                                    draftStage = value
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: icon)
                                        .font(.caption2)
                                    Text(label)
                                        .font(.caption.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(selected ? Color.crimzon : Color.cardSurface)
                                .foregroundStyle(selected ? .white : .secondary)
                                .overlay(
                                    Capsule().stroke(selected ? Color.crimzon : Color.surfaceBorder, lineWidth: 0.8)
                                )
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let saveError {
                    Text(saveError)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }

                // Sleek Capsule CTA
                Button {
                    guard !isSaving else { return }
                    saveError = nil
                    isSaving = true
                    Task {
                        defer { isSaving = false }
                        do {
                            try await store.syncStudentOnboardingToSupabase(
                                homeCountry: draftHome,
                                targetCountry: draftCountry,
                                universityUndecided: draftUndecided,
                                targetUniversity: draftUni,
                                studentStage: draftStage,
                                studentBio: draftBio
                            )
                            if isEditingProfile {
                                dismiss()
                            }
                        } catch {
                            saveError = error.localizedDescription
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Text(isEditingProfile ? String(localized: "onboarding.action.save_profile", defaultValue: "Save Profile") : String(localized: "common.continue", defaultValue: "Continue"))
                                .font(.headline)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.crimzon.opacity(isSaving ? 0.6 : 1.0))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .shadow(color: Color.crimzon.opacity(0.35), radius: 14, y: 6)
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
                .padding(.top, 4)

                if isEditingProfile {
                    HStack(spacing: 16) {
                        Button(String(localized: "auth.legal.privacy_title", defaultValue: "Privacy Policy")) {
                            activeLegalDoc = .privacy
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)

                        Button(String(localized: "auth.legal.terms_title", defaultValue: "Terms of Service")) {
                            activeLegalDoc = .terms
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) {
                        dismiss()
                        store.signOut()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    Button(String(localized: "account.delete.action", defaultValue: "Delete Account"), role: .destructive) {
                        showDeleteAccountSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                } else {
                    Button(String(localized: "account.delete.action", defaultValue: "Delete Account"), role: .destructive) {
                        showDeleteAccountSheet = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AltiqBackground())
        .sheet(isPresented: $showDeleteAccountSheet) {
            DeleteAccountSheet { dismiss() }
                .environmentObject(store)
        }
        .sheet(item: $activeLegalDoc) { doc in
            LegalDocumentSheet(doc: doc) { activeLegalDoc = nil }
        }
        .onAppear {
            draftHome = store.homeCountry
            draftCountry = store.targetCountry
            draftUndecided = store.universityUndecided
            draftUni = store.targetUniversity
            if !draftUndecided && (draftUni.isEmpty || draftUni.hasPrefix("Undecided")) {
                draftUni = UniversityCatalog.universities(in: draftCountry).first?.name ?? ""
            }
            draftStage = store.studentStage
            draftBio = store.studentBio
        }
    }
}
