import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: BTDTStore
    @StateObject private var supabase = SupabaseService.shared

    private var tabs: [(id: Int, title: String, icon: String)] {
        var base: [(id: Int, title: String, icon: String)] = [
            (0, "Home", "house.fill"),
            (1, "Mentors", "person.2.fill"),
            (2, "Chat", "bubble.left.and.bubble.right.fill"),
            (3, "Kit", "briefcase.fill"),
            (4, "Sessions", "calendar")
        ]
        if store.isAdmin || store.userRole == "admin" || supabase.currentRole == "admin" {
            base.append((5, "Admin", "shield.lefthalf.filled"))
        }
        return base
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch store.selectedTab {
                case 0: HomeView()
                case 1: PeersView()
                case 2: ChatView()
                case 3: KitView()
                case 5: AdminView()
                default: SessionsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentMargins(.bottom, store.isInChatThread ? 0 : 88, for: .scrollContent)

            if !store.isInChatThread {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.id) { tab in
                        let active = store.selectedTab == tab.id
                        Button {
                            store.isInChatThread = false
                            store.selectedTab = tab.id
                        } label: {
                            VStack(spacing: 3) {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 16, weight: active ? .semibold : .regular))
                                    if tab.id == 2 && store.threads.contains(where: \.unread) {
                                        Circle()
                                            .fill(Color.crimzon)
                                            .frame(width: 7, height: 7)
                                            .offset(x: 4, y: -2)
                                    }
                                }
                                Text(tab.title)
                                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .contentShape(Capsule())
                            .foregroundStyle(active ? Color.crimzon : Color.white.opacity(0.6))
                            .background(
                                Capsule()
                                    .fill(active ? Color.crimzon.opacity(0.18) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .modifier(LiquidGlassCapsuleModifier())
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
                .ignoresSafeArea(.keyboard)
            }
        }
        .tint(.crimzon)
        .preferredColorScheme(.dark)
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.cardSurface.opacity(0.96), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
            .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
    }
}
