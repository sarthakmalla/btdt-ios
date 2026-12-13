import SwiftUI

struct TopTabItem {
    let id: Int
    let title: String
    let icon: String
    var showBadge: Bool = false
}

struct TopTabStripView: View {
    let items: [TopTabItem]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.id) { tab in
                let active = selection == tab.id
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selection = tab.id
                    }
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: active ? .semibold : .regular))
                            if tab.showBadge {
                                Circle()
                                    .fill(Color.crimzon)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 4, y: -2)
                            }
                        }
                        Text(tab.title)
                            .font(.system(size: 9.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                    .foregroundStyle(active ? Color.crimzon : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .padding(.bottom, 7)
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(active ? Color.crimzon : Color.clear)
                            .frame(width: 24, height: 2.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 4)
    }
}

struct BlendedTopHeaderBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black.opacity(0.9), location: 0.72),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .ignoresSafeArea(edges: .top)
            )
    }
}

struct ContentView: View {
    @EnvironmentObject var store: BTDTStore
    @StateObject private var supabase = SupabaseService.shared
    @State private var showProfileSheet = false

    private var destinationLabel: String {
        store.universityUndecided ? store.targetCountry : store.targetUniversity
    }

    private var isAdminUser: Bool {
        store.isAdmin || store.userRole == "admin" || supabase.currentRole == "admin"
    }

    private var tabs: [TopTabItem] {
        [
            TopTabItem(id: 0, title: String(localized: "tab.home", defaultValue: "Home"), icon: "house.fill"),
            TopTabItem(id: 1, title: String(localized: "tab.mentors", defaultValue: "Mentors"), icon: "person.2.fill"),
            TopTabItem(id: 2, title: String(localized: "tab.chat", defaultValue: "Chat"), icon: "bubble.left.and.bubble.right.fill", showBadge: store.threads.contains(where: \.unread)),
            TopTabItem(id: 3, title: String(localized: "tab.kit", defaultValue: "Kit"), icon: "briefcase.fill"),
            TopTabItem(id: 4, title: String(localized: "tab.sessions", defaultValue: "Sessions"), icon: "calendar")
        ]
    }

    var body: some View {
        Group {
            if isAdminUser {
                NavigationStack {
                    ZStack {
                        AltiqBackground()
                        AdminView()
                    }
                }
            } else {
                NavigationStack {
                    ZStack {
                        AltiqBackground()

                        Group {
                            switch store.selectedTab {
                            case 0: HomeView()
                            case 1: PeersView()
                            case 2: ChatView()
                            case 3: KitView()
                            default: SessionsView()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if !store.isInChatThread {
                                VStack(spacing: 0) {
                                    // Row 1: Brand Logo + User Profile Pill
                                    HStack(spacing: 10) {
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                store.selectedTab = 0
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                BTDTLogoMark(size: 20)
                                                Text("BTDT")
                                                    .font(.title3.bold())
                                                    .foregroundStyle(.primary)
                                            }
                                        }
                                        .buttonStyle(.plain)

                                        Spacer()

                                        Button {
                                            showProfileSheet = true
                                        } label: {
                                            HStack(spacing: 8) {
                                                VStack(alignment: .trailing, spacing: 1) {
                                                    Text(store.userName.isEmpty ? String(localized: "role.student", defaultValue: "Student") : store.userName)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    Text("\(store.homeCountry) → \(destinationLabel)")
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundStyle(Color.crimzon)
                                                        .lineLimit(1)
                                                        .minimumScaleFactor(0.75)
                                                }
                                                PeerAvatarView(
                                                    name: store.userName.isEmpty ? "S" : store.userName,
                                                    avatarUrl: store.avatarUrl,
                                                    photoData: store.studentPhotoData,
                                                    size: 32
                                                )
                                                .overlay(Circle().stroke(Color.crimzon.opacity(0.4), lineWidth: 1))
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.top, 4)
                                    .padding(.bottom, 6)

                                    // Row 2: Facebook-style Top Tab Bar directly below BTDT
                                    TopTabStripView(
                                        items: tabs,
                                        selection: Binding(
                                            get: { store.selectedTab },
                                            set: { newVal in
                                                store.isInChatThread = false
                                                store.selectedTab = newVal
                                            }
                                        )
                                    )
                                }
                                .padding(.bottom, 6)
                                .modifier(BlendedTopHeaderBackdrop())
                            }
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
                .sheet(isPresented: $showProfileSheet) {
                    NavigationStack {
                        StudentOnboardingView(isEditingProfile: true)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button(String(localized: "common.done", defaultValue: "Done")) { showProfileSheet = false }
                                        .foregroundStyle(Color.crimzon)
                                }
                                .hideGlassBackground()
                            }
                    }
                    .preferredColorScheme(.light)
                }
            }
        }
        .tint(.crimzon)
        .preferredColorScheme(.light)
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.cardSurface, in: Capsule())
            .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.8))
            .shadow(color: Color.black.opacity(0.12), radius: 14, y: 6)
    }
}
