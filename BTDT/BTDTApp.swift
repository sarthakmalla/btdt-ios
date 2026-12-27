import SwiftUI
import UIKit

@MainActor
private final class AppPrivacyCurtain: ObservableObject {
    private var privacyWindows: [ObjectIdentifier: UIWindow] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.show() }
            }
        )
        observers.append(
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.show() }
            }
        )
        observers.append(
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        )
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func show() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let curtainBg = UIColor(red: 0.98, green: 0.97, blue: 0.96, alpha: 1.0)
        for scene in scenes {
            let key = ObjectIdentifier(scene)
            if let existing = privacyWindows[key] {
                existing.isHidden = false
                continue
            }
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.isUserInteractionEnabled = false
            window.backgroundColor = curtainBg
            let host = UIHostingController(rootView: PrivacyCurtainView())
            host.view.backgroundColor = curtainBg
            host.view.isOpaque = true
            window.rootViewController = host
            window.isHidden = false
            privacyWindows[key] = window
        }
        CATransaction.flush()
    }

    func hide() {
        for window in privacyWindows.values {
            window.isHidden = true
            window.rootViewController = nil
        }
        privacyWindows.removeAll()
    }
}

private struct PrivacyCurtainView: View {
    var body: some View {
        ZStack {
            Color(red: 0.98, green: 0.97, blue: 0.96)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                BTDTLogoMark(size: 56)
                Text(String(localized: "app.privacy_screen.title", defaultValue: "BTDT"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.crimzon)
            }
        }
    }
}

@main
struct BTDTApp: App {
    @StateObject private var store = BTDTStore()
    @StateObject private var supabase = SupabaseService.shared
    @StateObject private var privacyCurtain = AppPrivacyCurtain()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true
    @State private var splashMinElapsed = false
    @State private var showEmailVerifiedBanner = false
    @State private var bannerDismissTask: Task<Void, Never>? = nil
    @State private var showProfileLoadDeleteAccount = false

    private func dismissSplashIfReady() {
        guard showSplash, splashMinElapsed else { return }
        if !store.isSignedIn || store.isProfileLoaded || store.profileLoadFailed {
            withAnimation(.easeOut(duration: 0.4)) {
                showSplash = false
            }
        }
    }

    private func finishEmailVerification(with profile: RemoteProfile) {
        store.applyRemoteProfile(profile)
        let displayName = profile.full_name.isEmpty ? (store.userName.isEmpty ? "Student" : store.userName) : profile.full_name
        let displayEmail = (profile.email?.isEmpty == false) ? profile.email! : store.userEmail
        store.completeAuth(name: displayName, email: displayEmail, admin: profile.role == "admin")
        bannerDismissTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            showEmailVerifiedBanner = true
        }
        bannerDismissTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                showEmailVerifiedBanner = false
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    if !store.isSignedIn {
                        AuthView()
                    } else if !store.isProfileLoaded {
                        if store.profileLoadFailed {
                            VStack(spacing: 16) {
                                Image(systemName: "wifi.exclamationmark")
                                    .font(.system(size: 32, weight: .semibold))
                                    .foregroundStyle(Color.crimzon)
                                Text(String(localized: "app.profile_load_failed_title", defaultValue: "Couldn't load your profile"))
                                    .font(.headline)
                                Text(String(localized: "app.profile_load_failed_body", defaultValue: "Please check your connection and try again, or sign out."))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 32)
                                HStack(spacing: 12) {
                                    Button(String(localized: "common.retry", defaultValue: "Retry")) {
                                        Task { await store.loadFromSupabase() }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.crimzon)

                                    Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) {
                                        store.signOut()
                                    }
                                    .buttonStyle(.bordered)
                                }

                                Button(String(localized: "account.delete.action", defaultValue: "Delete Account"), role: .destructive) {
                                    showProfileLoadDeleteAccount = true
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                                .sheet(isPresented: $showProfileLoadDeleteAccount) {
                                    DeleteAccountSheet()
                                        .environmentObject(store)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AltiqBackground())
                        } else {
                            VStack(spacing: 12) {
                                ProgressView()
                                    .tint(Color.crimzon)
                                Text(String(localized: "app.loading_workspace", defaultValue: "Loading your workspace..."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AltiqBackground())
                        }
                    } else if store.isAdmin {
                        ContentView()
                    } else if store.accountStatus == "rejected" {
                        AccountRestrictedView()
                    } else if store.userRole.isEmpty {
                        RoleGateView()
                    } else if store.userRole == "mentor" && !store.mentorOnboarded {
                        MentorVerifyView()
                    } else if store.userRole == "mentor" {
                        MentorView()
                    } else if !store.studentOnboarded {
                        StudentOnboardingView()
                    } else {
                        ContentView()
                    }
                }
                .environmentObject(store)
                .opacity(showSplash ? 0 : 1)

                if showSplash {
                    SplashView(isLoading: splashMinElapsed && store.isSignedIn && !store.isProfileLoaded && !store.profileLoadFailed) {
                        if !store.isSignedIn || store.isProfileLoaded || store.profileLoadFailed {
                            withAnimation(.easeOut(duration: 0.4)) {
                                showSplash = false
                            }
                        }
                    }
                    .transition(.opacity)
                }

                if store.isSignedIn, store.isProfileLoaded, let errorMsg = store.lastError {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: "wifi.exclamationmark")
                                .foregroundStyle(Color.crimzon)
                            Text(errorMsg)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button(String(localized: "common.retry", defaultValue: "Retry")) {
                                Task { await store.loadFromSupabase() }
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.crimzon)
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    store.lastError = nil
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityLabel(String(localized: "common.dismiss", defaultValue: "Dismiss"))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(19)
                }

                if showEmailVerifiedBanner {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(String(localized: "app.email_verified", defaultValue: "Email verified"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.cardSurface)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
                        .padding(.top, 12)
                        .onTapGesture {
                            bannerDismissTask?.cancel()
                            withAnimation(.easeOut(duration: 0.25)) {
                                showEmailVerifiedBanner = false
                            }
                        }
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
                }

                if scenePhase != .active {
                    PrivacyCurtainView()
                        .allowsHitTesting(false)
                        .zIndex(100)
                }
            }
            .preferredColorScheme(.light)
            .tint(Color.crimzon)
            .task {
                guard showSplash else { return }
                try? await Task.sleep(for: .seconds(2.0))
                guard !Task.isCancelled else { return }
                splashMinElapsed = true
                dismissSplashIfReady()
            }
            .onChange(of: store.isProfileLoaded) { _, loaded in
                if loaded {
                    dismissSplashIfReady()
                }
            }
            .onChange(of: store.profileLoadFailed) { _, failed in
                if failed {
                    dismissSplashIfReady()
                }
            }
            .onChange(of: store.isSignedIn) { _, signedIn in
                if !signedIn {
                    dismissSplashIfReady()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    privacyCurtain.hide()
                    if store.isSignedIn {
                        Task {
                            await store.loadFromSupabase()
                            await store.syncCalendarIfNeeded()
                        }
                    }
                } else {
                    privacyCurtain.show()
                }
            }
            .task(id: scenePhase == .active && store.isSignedIn) {
                guard scenePhase == .active && store.isSignedIn else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled, scenePhase == .active, store.isSignedIn else { break }
                    if !store.isInChatThread {
                        await store.loadFromSupabase()
                    }
                }
            }
            .onOpenURL { url in
                if SupabaseService.isPasswordRecoveryURL(url) {
                    showSplash = false
                    Task { await supabase.handlePasswordRecoveryURL(url) }
                } else if SupabaseService.isAuthCallbackURL(url) {
                    showSplash = false
                    Task {
                        let outcome = await supabase.handleAuthCallbackURL(url)
                        if case .verified(let profile) = outcome {
                            finishEmailVerification(with: profile)
                        }
                    }
                }
            }
            .sheet(isPresented: $supabase.showPasswordResetSheet, onDismiss: {
                supabase.dismissPasswordReset()
            }) {
                PasswordResetSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $supabase.showEmailConfirmationErrorSheet, onDismiss: {
                supabase.dismissEmailConfirmationError()
            }) {
                EmailConfirmationErrorSheet()
                    .environmentObject(store)
            }
            .alert(
                String(localized: "app.switch_account.title", defaultValue: "Switch Account?"),
                isPresented: Binding(
                    get: { supabase.pendingEmailConfirmation != nil },
                    set: { if !$0 { supabase.cancelPendingEmailConfirmation() } }
                ),
                presenting: supabase.pendingEmailConfirmation
            ) { pending in
                Button(String(localized: "app.switch_account.confirm", defaultValue: "Sign Out & Verify"), role: .destructive) {
                    supabase.cancelPendingEmailConfirmation()
                    store.signOut()
                    Task {
                        if let profile = await supabase.completePendingEmailConfirmation(pending) {
                            finishEmailVerification(with: profile)
                        }
                    }
                }
                Button(String(localized: "app.switch_account.keep", defaultValue: "Keep Current Account"), role: .cancel) {
                    supabase.cancelPendingEmailConfirmation()
                }
            } message: { pending in
                let currentEmail = store.userEmail.isEmpty ? String(localized: "app.switch_account.another", defaultValue: "another account") : store.userEmail
                let incomingEmail = (pending.user.email?.isEmpty == false) ? pending.user.email! : String(localized: "app.switch_account.new", defaultValue: "this new account")
                Text(String(localized: "app.switch_account.message", defaultValue: "You're currently signed in as \(currentEmail). Sign out and continue as \(incomingEmail)?"))
            }
            .alert(
                String(localized: "auth.error.session_save_title", defaultValue: "Sign In Required"),
                isPresented: Binding(
                    get: { supabase.keychainSaveFailureMessage != nil },
                    set: { if !$0 { supabase.keychainSaveFailureMessage = nil } }
                )
            ) {
                Button(String(localized: "common.ok", defaultValue: "OK"), role: .cancel) {
                    supabase.keychainSaveFailureMessage = nil
                }
            } message: {
                Text(supabase.keychainSaveFailureMessage ?? String(localized: "auth.error.keychain_save_failed", defaultValue: "Could not securely save your session. Please sign in again."))
            }
        }
    }
}

struct AccountRestrictedView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var showDeleteAccountSheet = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 44))
                .foregroundStyle(.red)
            Text(String(localized: "app.restricted.title", defaultValue: "Account Not Approved"))
                .font(.title2.bold())
            Text(String(localized: "app.restricted.subtitle", defaultValue: "Your BTDT account was not approved by an administrator. Contact support or sign in with another account."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button(String(localized: "common.sign_out", defaultValue: "Sign Out"), role: .destructive) {
                store.signOut()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.crimzon)

            Button(String(localized: "account.delete.action", defaultValue: "Delete Account"), role: .destructive) {
                showDeleteAccountSheet = true
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.red)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AltiqBackground())
        .sheet(isPresented: $showDeleteAccountSheet) {
            DeleteAccountSheet()
                .environmentObject(store)
        }
    }
}

extension Color {
    // Editorial Warm Alabaster & Coral Light Mode palette
    static let obsidian = Color(red: 246/255, green: 244/255, blue: 239/255)    // #F6F4EF warm stone canvas
    static let cardSurface = Color(red: 255/255, green: 255/255, blue: 255/255) // #FFFFFF crisp card surface
    static let crimzon = Color(red: 232/255, green: 74/255, blue: 36/255)       // #E84A24 rich terracotta coral
    static let crimzonDeep = Color(red: 252/255, green: 234/255, blue: 227/255) // #FCEAE3 sunlit peach tint
    static let surfaceBorder = Color.black.opacity(0.08)
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func hideGlassBackground() -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

struct AltiqBackground: View {
    var body: some View {
        ZStack {
            Color.obsidian.ignoresSafeArea()

            // Subtle Alpine Backdrop for Light Mode
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Image("mountain_far")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.65)
                        .opacity(0.08)
                    Image("mountain_mid")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.52)
                        .opacity(0.11)
                    Image("mountain_fg")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.4)
                        .opacity(0.15)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.34),
                            .init(color: .black, location: 0.62)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .ignoresSafeArea()

            // Soft Coral Horizon Wash
            RadialGradient(
                colors: [Color.crimzon.opacity(0.10), Color.crimzonDeep.opacity(0.35), Color.clear],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [Color.obsidian.opacity(0.15), Color.obsidian.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

struct PeerAvatarView: View {
    let name: String
    var avatarUrl: String? = nil
    var photoData: Data? = nil
    var size: CGFloat = 40

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? "B" : trimmed).prefix(1)).uppercased()
    }

    var body: some View {
        Group {
            if let data = photoData, let uiImg = UIImage(data: data) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
            } else if let url = SupabaseService.validatedAvatarURL(avatarUrl) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                    } else {
                        monogram
                    }
                }
            } else {
                monogram
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var monogram: some View {
        Circle()
            .fill(Color.crimzon.opacity(0.18))
            .overlay(
                Text(initial)
                    .font(.system(size: max(12, size * 0.38), weight: .bold))
                    .foregroundStyle(Color.crimzon)
            )
    }
}

struct BTDTLogoMark: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(red: 24/255, green: 24/255, blue: 27/255))
                .frame(width: size * 1.25, height: size)
            HStack(spacing: size * 0.14) {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .black))
                    .foregroundStyle(.white)
                Circle()
                    .fill(Color.crimzon)
                    .frame(width: size * 0.22, height: size * 0.22)
            }
        }
    }
}

struct SplashView: View {
    var isLoading: Bool = false
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            AltiqBackground()

            VStack(spacing: 14) {
                BTDTLogoMark(size: 46)
                    .shadow(color: Color.crimzon.opacity(0.22), radius: 18, y: 6)

                Text(String(localized: "splash.badge", defaultValue: "30+ GLOBAL CAMPUSES · VERIFIED SENIOR MENTORS"))
                    .font(.caption2.monospaced().weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(Color.crimzon)
                    .multilineTextAlignment(.center)

                Text(String(localized: "splash.headline", defaultValue: "Find your student buddy before you move abroad."))
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                Text(String(localized: "splash.subtitle", defaultValue: "Real seniors from your home country already at campus."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(Color.crimzon)
                        Text(String(localized: "app.loading_workspace", defaultValue: "Loading your workspace..."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 10)
                }
            }
        }
        .onTapGesture(perform: onDismiss)
    }
}
