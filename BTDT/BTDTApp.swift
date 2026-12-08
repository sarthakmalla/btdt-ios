import SwiftUI

@main
struct BTDTApp: App {
    @StateObject private var store = BTDTStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true
    @State private var splashMinElapsed = false

    private func dismissSplashIfReady() {
        guard showSplash, splashMinElapsed else { return }
        if !store.isSignedIn || store.isProfileLoaded {
            withAnimation(.easeOut(duration: 0.4)) {
                showSplash = false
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
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(Color.crimzon)
                            Text("Loading your workspace...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AltiqBackground())
                    } else if store.isAdmin || store.userRole == "admin" {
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
                    SplashView(isLoading: splashMinElapsed && store.isSignedIn && !store.isProfileLoaded) {
                        if !store.isSignedIn || store.isProfileLoaded {
                            withAnimation(.easeOut(duration: 0.4)) {
                                showSplash = false
                            }
                        }
                    }
                    .transition(.opacity)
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
            .onChange(of: store.isSignedIn) { _, signedIn in
                if !signedIn {
                    dismissSplashIfReady()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && store.isSignedIn {
                    Task { await store.loadFromSupabase() }
                }
            }
        }
    }
}

struct AccountRestrictedView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 44))
                .foregroundStyle(.red)
            Text("Account Not Approved")
                .font(.title2.bold())
            Text("Your BTDT account was not approved by an administrator. Contact support or sign in with another account.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button("Sign Out", role: .destructive) {
                store.signOut()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.crimzon)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AltiqBackground())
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
        if #available(iOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

struct LiquidGlassSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let strokeColor = tint != nil ? Color.crimzon.opacity(0.26) : Color.surfaceBorder
        content
            .background {
                if tint != nil {
                    LinearGradient(
                        colors: [Color.crimzon.opacity(0.10), Color.crimzonDeep, Color.cardSurface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else {
                    Color.cardSurface
                }
            }
            .overlay(shape.stroke(strokeColor, lineWidth: 0.75))
            .clipShape(shape)
    }
}

struct LiquidGlassPillModifier: ViewModifier {
    var tint: Color? = nil
    var interactive: Bool = true

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            let base = tint != nil ? Glass.regular.tint(tint) : Glass.regular.tint(Color.white.opacity(0.72))
            content
                .glassEffect(base.interactive(interactive), in: Capsule())
        } else {
            content
                .background((tint ?? Color.cardSurface), in: Capsule())
                .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.8))
        }
    }
}

extension View {
    func liquidGlassSurface(cornerRadius: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassSurfaceModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func liquidGlassPill(tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(LiquidGlassPillModifier(tint: tint, interactive: interactive))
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
                .drawingGroup()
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
            } else if let urlStr = avatarUrl, !urlStr.isEmpty, let url = URL(string: urlStr) {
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

                Text("30+ GLOBAL CAMPUSES · VERIFIED SENIOR MENTORS")
                    .font(.caption2.monospaced().weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(Color.crimzon)
                    .multilineTextAlignment(.center)

                Text("Find your student buddy before you move abroad.")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                Text("Real seniors from your home country already at campus.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(Color.crimzon)
                        Text("Loading your workspace...")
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
