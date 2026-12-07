import SwiftUI

@main
struct BTDTApp: App {
    @StateObject private var store = BTDTStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true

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
                    SplashView {
                        withAnimation(.easeOut(duration: 0.4)) {
                            showSplash = false
                        }
                    }
                    .transition(.opacity)
                }
            }
            .preferredColorScheme(.dark)
            .tint(Color.crimzon)
            .onAppear {
                if store.isSignedIn {
                    showSplash = false
                }
            }
            .task {
                guard !store.isSignedIn, showSplash else { return }
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.4)) {
                    showSplash = false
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
    static let obsidian = Color(red: 20/255, green: 18/255, blue: 19/255)      // #141213
    static let cardSurface = Color(red: 28/255, green: 28/255, blue: 30/255)   // #1c1c1e
    static let crimzon = Color(red: 255/255, green: 90/255, blue: 46/255)      // #ff5a2e
    static let crimzonDeep = Color(red: 58/255, green: 26/255, blue: 18/255)   // #3a1a12
}

struct AltiqBackground: View {
    var body: some View {
        ZStack {
            Color.obsidian.ignoresSafeArea()

            // Website First-Page Mountain Graphics
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Image("mountain_far")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.65)
                        .opacity(0.32)
                    Image("mountain_mid")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.52)
                        .opacity(0.42)
                    Image("mountain_fg")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height * 0.4)
                        .opacity(0.55)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
            .ignoresSafeArea()

            // Altiq Dawn Sunrise / Crimzon Horizon Glow
            RadialGradient(
                colors: [Color.crimzon.opacity(0.24), Color.crimzonDeep.opacity(0.22), Color.clear],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [Color.obsidian.opacity(0.45), Color.obsidian.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

struct BTDTLogoMark: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(.white)
                .frame(width: size * 1.25, height: size)
            HStack(spacing: size * 0.14) {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .black))
                    .foregroundStyle(Color.obsidian)
                Circle()
                    .fill(Color.crimzon)
                    .frame(width: size * 0.22, height: size * 0.22)
            }
        }
    }
}

struct SplashView: View {
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            AltiqBackground()

            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color.black)
                        .frame(width: 88, height: 88)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Color.white.opacity(0.22), lineWidth: 1)
                        )
                        .shadow(color: Color.crimzon.opacity(0.45), radius: 24, y: 8)
                    BTDTLogoMark(size: 36)
                }

                Text("30+ GLOBAL CAMPUSES · VERIFIED SENIOR MENTORS")
                    .font(.caption2.monospaced().weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(Color.crimzon)
                    .multilineTextAlignment(.center)

                Text("Find your student buddy before you move abroad.")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                Text("Real seniors from your home country already at campus.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
        .onTapGesture(perform: onDismiss)
    }
}
