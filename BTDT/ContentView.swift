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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.isInChatThread {
                FloatingGlassTabDock(
                    tabs: tabs,
                    selectedTab: store.selectedTab,
                    unreadTabId: store.threads.contains(where: \.unread) ? 2 : nil
                ) { tabId in
                    store.isInChatThread = false
                    store.selectedTab = tabId
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
            }
        }
        .ignoresSafeArea(.keyboard)
        .tint(.crimzon)
        .preferredColorScheme(.light)
    }
}

struct FloatingGlassTabDock: View {
    let tabs: [(id: Int, title: String, icon: String)]
    let selectedTab: Int
    var unreadTabId: Int? = nil
    let onSelect: (Int) -> Void
    @Namespace private var tabGlassNS

    var body: some View {
        dockBody
    }

    @ViewBuilder
    private var dockBody: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 4) {
                tabRow
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .glassEffect(.regular.tint(Color.white.opacity(0.65)).interactive(), in: Capsule())
                    .overlay(Capsule().stroke(Color.surfaceBorder.opacity(0.7), lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.10), radius: 14, y: 6)
            }
        } else {
            tabRow
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .modifier(LiquidGlassCapsuleModifier())
        }
    }

    private var tabRow: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.id) { tab in
                let active = selectedTab == tab.id
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        onSelect(tab.id)
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: active ? .semibold : .regular))
                            if unreadTabId == tab.id {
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
                    .foregroundStyle(active ? Color.crimzon : Color.secondary)
                    .background {
                        if active {
                            Capsule()
                                .fill(Color.crimzon.opacity(0.14))
                                .matchedGeometryEffect(id: "active_tab_pill", in: tabGlassNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.white.opacity(0.65)).interactive(), in: Capsule())
                .overlay(Capsule().stroke(Color.surfaceBorder.opacity(0.7), lineWidth: 0.6))
                .shadow(color: Color.black.opacity(0.10), radius: 14, y: 6)
        } else {
            content
                .background(Color.cardSurface, in: Capsule())
                .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.8))
                .shadow(color: Color.black.opacity(0.12), radius: 14, y: 6)
        }
    }
}
