import SwiftUI

struct DockTabItem: Identifiable {
    let id: Int
    let title: String
    let icon: String
    var showBadge: Bool = false
}

struct FloatingDockBar: View {
    let tabs: [DockTabItem]
    @Binding var selectedTab: Int
    var onSelect: (() -> Void)? = nil
    @Namespace private var pillNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let active = selectedTab == tab.id
                Button {
                    onSelect?()
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        selectedTab = tab.id
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: active ? .semibold : .regular))
                                .scaleEffect(active ? 1.06 : 1.0)
                            if tab.showBadge {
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
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
                    .foregroundStyle(active ? Color.crimzon : Color.secondary)
                    .background {
                        if active {
                            Capsule()
                                .fill(Color.crimzon.opacity(0.14))
                                .matchedGeometryEffect(id: "active_dock_pill", in: pillNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .modifier(LiquidGlassCapsuleModifier())
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: BTDTStore
    @StateObject private var supabase = SupabaseService.shared

    private var tabs: [DockTabItem] {
        var base: [DockTabItem] = [
            DockTabItem(id: 0, title: "Home", icon: "house.fill"),
            DockTabItem(id: 1, title: "Mentors", icon: "person.2.fill"),
            DockTabItem(id: 2, title: "Chat", icon: "bubble.left.and.bubble.right.fill", showBadge: store.threads.contains(where: \.unread)),
            DockTabItem(id: 3, title: "Kit", icon: "briefcase.fill"),
            DockTabItem(id: 4, title: "Sessions", icon: "calendar")
        ]
        if store.isAdmin || store.userRole == "admin" || supabase.currentRole == "admin" {
            base.append(DockTabItem(id: 5, title: "Admin", icon: "shield.lefthalf.filled"))
        }
        return base
    }

    var body: some View {
        ZStack {
            switch store.selectedTab {
            case 0: HomeView()
            case 1: PeersView()
            case 2: ChatView()
            case 3: KitView()
            case 5: AdminView()
            default: SessionsView()
            }
        }
        .id(store.selectedTab)
        .transition(.opacity.combined(with: .scale(scale: 0.985)))
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: store.selectedTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.isInChatThread {
                FloatingDockBar(tabs: tabs, selectedTab: $store.selectedTab) {
                    store.isInChatThread = false
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
                .background(Color.clear)
            }
        }
        .ignoresSafeArea(.keyboard)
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
