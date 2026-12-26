import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        List {
            Section {
                    if store.threads.isEmpty {
                        Text(String(localized: "chat.list.empty", defaultValue: "No messages yet. Message a mentor from the Mentors tab."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                    ForEach($store.threads) { $thread in
                        NavigationLink(destination: ChatThreadView(thread: $thread)) {
                            HStack(spacing: 12) {
                                PeerAvatarView(name: thread.peer.name, avatarUrl: thread.peer.avatarUrl, size: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        HStack(spacing: 6) {
                                            Text(thread.peer.name).font(.headline)
                                            if thread.unread {
                                                Circle()
                                                    .fill(Color.crimzon)
                                                    .frame(width: 8, height: 8)
                                            }
                                        }
                                        Spacer()
                                        Text(thread.messages.last?.timestamp ?? "")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(thread.lastPreviewText)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    HStack {
                        Text(String(localized: "chat.list.header", defaultValue: "Messages"))
                        Spacer()
                        Label(String(localized: "chat.safe.badge", defaultValue: "Safe-Chat"), systemImage: "shield.checkered")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.crimzon)
                            .textCase(nil)
                    }
                }
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .scrollContentBackground(.hidden)
            .modifier(ActiveThreadPush(threads: $store.threads))
    }
}

/// Pushes the ChatThreadView requested via `store.activeThreadId`, then clears it so going back doesn't reopen it.
struct ActiveThreadPush: ViewModifier {
    @EnvironmentObject var store: BTDTStore
    @Binding var threads: [ChatThread]
    @State private var pushedId: UUID? = nil

    private func consume() {
        guard let id = store.activeThreadId else { return }
        store.activeThreadId = nil
        if let current = pushedId, current != id {
            // Already inside another chat: pop it, then push the requested one.
            pushedId = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pushedId = id }
        } else {
            pushedId = id
        }
    }

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: Binding(
                get: { pushedId != nil },
                set: { if !$0 { pushedId = nil } }
            )) {
                if let id = pushedId, let idx = threads.firstIndex(where: { $0.id == id }) {
                    ChatThreadView(thread: $threads[idx])
                }
            }
            .onAppear { consume() }
            .onChange(of: store.activeThreadId) { _ in consume() }
    }
}

private enum ChatImageDecodeCache {
    static let cache: NSCache<NSUUID, UIImage> = {
        let c = NSCache<NSUUID, UIImage>()
        c.countLimit = 40
        return c
    }()

    static func image(for id: UUID, data: Data) -> UIImage? {
        let key = id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        guard let decoded = UIImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }
}

private struct RemoteChatImage: View {
    let urlString: String
    let onTap: (Data) -> Void
    @State private var imageData: Data?
    @State private var uiImage: UIImage?
    @State private var loadFailed = false

    private func loadImage() async {
        loadFailed = false
        do {
            let data = try await SupabaseService.shared.fetchAuthenticatedData(from: urlString)
            let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                UIImage(data: data)
            }.value
            if let decoded {
                self.imageData = data
                self.uiImage = decoded
            } else {
                self.loadFailed = true
            }
        } catch {
            self.loadFailed = true
        }
    }

    var body: some View {
        Group {
            if let data = imageData, let uiImg = uiImage {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: 220, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture { onTap(data) }
            } else if loadFailed {
                Button {
                    Task { await loadImage() }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.title3)
                        Text(String(localized: "chat.photo.tap_reload", defaultValue: "Tap to reload photo"))
                            .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .frame(width: 180, height: 110)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.cardSurface)
                    .frame(width: 180, height: 120)
                    .overlay(ProgressView().tint(Color.crimzon))
            }
        }
        .task(id: urlString) {
            guard imageData == nil else { return }
            await loadImage()
        }
    }
}

private struct PreviewImageItem: Identifiable {
    let id = UUID()
    let data: Data
}

private struct ChatThreadBackdrop: View, Equatable {
    static func == (lhs: ChatThreadBackdrop, rhs: ChatThreadBackdrop) -> Bool { true }

    var body: some View {
        ZStack {
            AltiqBackground()

            LinearGradient(
                colors: [
                    Color.obsidian.opacity(0.42),
                    Color.crimzonDeep.opacity(0.16),
                    Color.obsidian.opacity(0.58)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [Color.crimzon.opacity(0.07), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()

            Canvas { context, size in
                let spacing: CGFloat = 22
                let radius: CGFloat = 1.2
                var y: CGFloat = spacing / 2
                while y < size.height {
                    var x: CGFloat = spacing / 2
                    while x < size.width {
                        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(Color.black.opacity(0.032)))
                        x += spacing
                    }
                    y += spacing
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .drawingGroup()
        .ignoresSafeArea()
    }
}

private final class ChatPollState {
    var isPolling = false
    var lastActivity = Date()
    var isInputFocused = false
}

private struct ChatComposerBar: View {
    let peerName: String
    @Binding var restoredDraft: String?
    let onTypingActivity: () -> Void
    let onFocusChange: (Bool) -> Void
    let onPickPhoto: () -> Void
    let onPickPdf: () -> Void
    let onSend: (String) -> Void

    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 8) {
            Menu {
                Button {
                    onPickPhoto()
                } label: {
                    Label(String(localized: "chat.attach.photo", defaultValue: "Photo from Gallery"), systemImage: "photo.on.rectangle")
                }
                Button {
                    onPickPdf()
                } label: {
                    Label(String(localized: "chat.attach.pdf", defaultValue: "Attach PDF"), systemImage: "doc.fill")
                }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.crimzon)
            }

            TextField(String(localized: "peers.group_chat.input_placeholder", defaultValue: "Message \(peerName)..."), text: $draft)
                .focused($inputFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.05))
                .clipShape(Capsule())
                .contentShape(Capsule())
                .onTapGesture { inputFocused = true }
                .onChange(of: draft) { _, newValue in
                    if !newValue.isEmpty { onTypingActivity() }
                }
                .onChange(of: inputFocused) { _, focused in
                    onFocusChange(focused)
                }
                .onChange(of: restoredDraft) { _, incoming in
                    guard let incoming else { return }
                    if draft.isEmpty { draft = incoming }
                    restoredDraft = nil
                }

            Button {
                let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                draft = ""
                onSend(trimmed)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.crimzon)
                    .opacity(canSend ? 1.0 : 0.38)
                    .scaleEffect(canSend ? 1.0 : 0.88)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: canSend)
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.cardSurface)
        .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.8))
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
}

struct ChatThreadView: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    @Binding var thread: ChatThread
    @State private var restoredDraft: String? = nil
    @State private var scrollToBottomTrigger = 0
    @State private var showSafetyPopup = false
    @State private var showPhotoPicker = false
    @State private var showPdfImporter = false
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var previewImage: PreviewImageItem? = nil
    @State private var blockedWarning: String? = nil
    @State private var inFlightIds: Set<UUID> = []
    @State private var pollState = ChatPollState()

    private func ensureRemoteThreadId() async throws -> String? {
        if let rid = thread.remoteId { return rid }
        guard SupabaseConfig.isConfigured else { return thread.id.uuidString.lowercased() }
        guard let peerId = thread.peer.remoteId else {
            throw NSError(domain: "BTDTChat", code: 400, userInfo: [NSLocalizedDescriptionKey: "Cannot message user without a server profile."])
        }
        let isMentorSide = thread.isMentorThread || store.userRole == "mentor"
        let created: RemoteChatThread?
        if isMentorSide {
            guard let myId = SupabaseService.shared.currentUserId else {
                throw NSError(domain: "BTDTChat", code: 401, userInfo: [NSLocalizedDescriptionKey: "You must be signed in to start a chat."])
            }
            created = try await SupabaseService.shared.createOrGetThread(studentId: peerId, mentorId: myId)
        } else {
            created = try await SupabaseService.shared.createOrGetThread(mentorId: peerId)
        }
        if let created {
            thread.remoteId = created.id
            return created.id
        }
        throw NSError(domain: "BTDTChat", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not initialize conversation."])
    }

    @discardableResult
    private func refreshMessages() async -> Bool {
        guard SupabaseConfig.isConfigured, !pollState.isPolling, let rid = thread.remoteId else { return true }
        pollState.isPolling = true
        defer { pollState.isPolling = false }
        let remote: [RemoteChatMessage]
        do {
            remote = try await SupabaseService.shared.fetchMessages(threadId: rid)
        } catch {
            return false
        }
        let uid = SupabaseService.shared.currentUserId
        let existingRemoteIds = Set(thread.messages.compactMap(\.remoteId))
        let remoteIds = Set(remote.map(\.id))
        let hasNewOrChanged = (remoteIds != existingRemoteIds) || (remote.count != thread.messages.filter { $0.remoteId != nil }.count)
        guard hasNewOrChanged else { return true }

        let oldByRemote = Dictionary(thread.messages.compactMap { msg -> (String, ChatMessage)? in
            guard let mid = msg.remoteId else { return nil }
            return (mid, msg)
        }, uniquingKeysWith: { first, _ in first })
        let oldByImageUrl = Dictionary(thread.messages.compactMap { msg -> (String, Data)? in
            guard let url = msg.imageUrl, let data = msg.imageData else { return nil }
            return (url, data)
        }, uniquingKeysWith: { first, _ in first })

        var merged = remote.map { m in
            let old = oldByRemote[m.id]
            let cachedImg = old?.imageData ?? m.image_url.flatMap { oldByImageUrl[$0] }
            return ChatMessage(
                id: UUID(uuidString: m.id) ?? BTDTStore.deterministicUUID(seed: "msg:\(m.id)"),
                remoteId: m.id,
                text: m.text,
                isFromMe: m.sender_id == uid,
                timestamp: BTDTStore.formatMessageTimestamp(m.created_at),
                imageData: cachedImg,
                imageUrl: m.image_url,
                pdfName: m.pdf_name,
                pdfUrl: m.pdf_url
            )
        }
        let pendingLocal = thread.messages.filter { $0.remoteId == nil && inFlightIds.contains($0.id) }
        merged.append(contentsOf: pendingLocal)
        pollState.lastActivity = Date()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            thread.messages = merged
        }
        store.syncThread(thread)
        store.markThreadRead(threadId: rid, messageCount: remote.count)
        return true
    }

    private func failLocalMessage(_ id: UUID, reason: String) {
        inFlightIds.remove(id)
        withAnimation(.easeOut(duration: 0.2)) {
            thread.messages.removeAll { $0.id == id }
        }
        store.syncThread(thread)
        blockedWarning = reason
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(thread.messages) { msg in
                        HStack {
                            if msg.isFromMe { Spacer() }
                            VStack(alignment: msg.isFromMe ? .trailing : .leading, spacing: 6) {
                                if let data = msg.imageData, let uiImg = ChatImageDecodeCache.image(for: msg.id, data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: 220, maxHeight: 180)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .onTapGesture {
                                            previewImage = PreviewImageItem(data: data)
                                        }
                                } else if let imageUrl = msg.imageUrl {
                                    RemoteChatImage(urlString: imageUrl) { loadedData in
                                        previewImage = PreviewImageItem(data: loadedData)
                                    }
                                } else if let pdf = msg.pdfName {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.fill")
                                            .font(.title3)
                                            .foregroundStyle(msg.isFromMe ? .white : Color.crimzon)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pdf)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(msg.isFromMe ? .white : .primary)
                                                .lineLimit(1)
                                            Text(msg.pdfUrl == nil
                                                 ? String(localized: "chat.pdf.uploading", defaultValue: "Uploading PDF...")
                                                 : String(localized: "chat.pdf.document", defaultValue: "PDF Document"))
                                                .font(.caption2)
                                                .foregroundStyle(msg.isFromMe ? .white.opacity(0.75) : .secondary)
                                        }
                                    }
                                    .padding(10)
                                    .background(msg.isFromMe ? Color.crimzon : Color.cardSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(msg.isFromMe ? Color.clear : Color.surfaceBorder, lineWidth: 0.8)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .shadow(color: Color.black.opacity(msg.isFromMe ? 0.08 : 0.04), radius: 4, y: 2)
                                    .onTapGesture {
                                        guard let urlStr = msg.pdfUrl else {
                                            blockedWarning = String(localized: "chat.pdf.error.syncing", defaultValue: "PDF attachment URL is still syncing or unavailable.")
                                            return
                                        }
                                        Task {
                                            if let signed = await SupabaseService.shared.signedChatAttachmentURL(from: urlStr) {
                                                let opened = await UIApplication.shared.open(signed)
                                                if !opened {
                                                    blockedWarning = String(localized: "chat.pdf.error.open_viewer", defaultValue: "Could not open PDF viewer.")
                                                }
                                            } else {
                                                blockedWarning = String(localized: "chat.pdf.error.authorize", defaultValue: "Could not authorize PDF download link.")
                                            }
                                        }
                                    }
                                } else {
                                    Text(msg.text)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(msg.isFromMe ? Color.crimzon : Color.cardSurface)
                                        .foregroundStyle(msg.isFromMe ? .white : .primary)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .stroke(msg.isFromMe ? Color.clear : Color.surfaceBorder, lineWidth: 0.8)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                        .shadow(color: Color.black.opacity(msg.isFromMe ? 0.08 : 0.04), radius: 4, y: 2)
                                }
                            }
                            if !msg.isFromMe { Spacer() }
                        }
                        .opacity(inFlightIds.contains(msg.id) ? 0.65 : 1.0)
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: msg.isFromMe ? .trailing : .leading)
                                    .combined(with: .scale(scale: 0.92, anchor: msg.isFromMe ? .bottomTrailing : .bottomLeading))
                                    .combined(with: .opacity),
                                removal: .opacity
                            )
                        )
                    }
                    Color.clear.frame(height: 1).id("chat_bottom_anchor")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: thread.messages.count) { _, _ in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
                }
            }
            .onChange(of: scrollToBottomTrigger) { _, _ in
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
            }
            }

            if let warning = blockedWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                    Text(warning)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.14))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            ChatComposerBar(
                peerName: thread.peer.name,
                restoredDraft: $restoredDraft,
                onTypingActivity: { pollState.lastActivity = Date() },
                onFocusChange: { focused in
                    pollState.isInputFocused = focused
                    if focused { scrollToBottomTrigger &+= 1 }
                },
                onPickPhoto: { showPhotoPicker = true },
                onPickPdf: { showPdfImporter = true },
                onSend: { trimmed in
                    blockedWarning = nil
                    pollState.lastActivity = Date()
                    let localMsg = ChatMessage(text: trimmed, isFromMe: true, timestamp: String(localized: "time.now", defaultValue: "Now"))
                    inFlightIds.insert(localMsg.id)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        thread.messages.append(localMsg)
                    }
                    store.syncThread(thread)
                    Task {
                        do {
                            guard let tid = try await ensureRemoteThreadId() else {
                                failLocalMessage(localMsg.id, reason: String(localized: "chat.error.open_thread", defaultValue: "Unable to open chat thread."))
                                return
                            }
                            try await SupabaseService.shared.sendChatMessage(threadId: tid, text: trimmed)
                            inFlightIds.remove(localMsg.id)
                            await refreshMessages()
                        } catch let modError as ChatModerationError {
                            restoredDraft = trimmed
                            failLocalMessage(localMsg.id, reason: modError.localizedDescription)
                        } catch {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.error.send_message", defaultValue: "Failed to send message: \(error.localizedDescription)"))
                        }
                    }
                }
            )
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: blockedWarning)
        .background(ChatThreadBackdrop().equatable())
        .navigationTitle(thread.peer.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSafetyPopup = true
                } label: {
                    Image(systemName: "shield.checkered")
                        .foregroundStyle(Color.crimzon)
                }
            }
            .hideGlassBackground()
        }
        .onAppear {
            store.isInChatThread = true
            let remoteCount = thread.messages.filter { $0.remoteId != nil }.count
            store.markThreadRead(threadId: thread.remoteId, messageCount: remoteCount)
            if !store.safeProtocolAccepted {
                showSafetyPopup = true
            }
        }
        .task(id: thread.remoteId ?? thread.id.uuidString) {
            _ = try? await ensureRemoteThreadId()
            var consecutiveFailures = (await refreshMessages()) ? 0 : 1
            while !Task.isCancelled {
                let delay: Double
                if consecutiveFailures > 0 {
                    delay = min(30.0, 3.0 * pow(2.0, Double(consecutiveFailures - 1)))
                } else {
                    let isActive = pollState.isInputFocused || Date().timeIntervalSince(pollState.lastActivity) < 20
                    delay = isActive ? 2.0 : 3.0
                }
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { break }
                if store.isInChatThread {
                    let ok = await refreshMessages()
                    consecutiveFailures = ok ? 0 : min(consecutiveFailures + 1, 5)
                }
            }
        }
        .onDisappear {
            store.isInChatThread = false
            store.syncThread(thread)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
        .onChange(of: selectedPhoto) { _, newItem in
            guard let item = newItem else { return }
            Task {
                defer { selectedPhoto = nil }
                var localId: UUID? = nil
                do {
                    if let raw = try await item.loadTransferable(type: Data.self) {
                        let compressed = SupabaseService.shared.normalizedJPEGData(from: raw)
                        let localMsg = ChatMessage(text: "", isFromMe: true, timestamp: String(localized: "time.now", defaultValue: "Now"), imageData: compressed)
                        localId = localMsg.id
                        inFlightIds.insert(localMsg.id)
                        thread.messages.append(localMsg)
                        store.syncThread(thread)
                        guard let tid = try await ensureRemoteThreadId() else {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.error.open_thread", defaultValue: "Unable to open chat thread."))
                            return
                        }
                        guard let imgUrl = try await SupabaseService.shared.uploadChatAttachment(data: compressed, filename: "photo.jpg", contentType: "image/jpeg") else {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.photo.error.upload", defaultValue: "Photo upload failed."))
                            return
                        }
                        if let idx = thread.messages.firstIndex(where: { $0.id == localMsg.id }) {
                            thread.messages[idx].imageUrl = imgUrl
                        }
                        try await SupabaseService.shared.sendChatMessage(threadId: tid, text: "", imageUrl: imgUrl)
                        inFlightIds.remove(localMsg.id)
                        await refreshMessages()
                    }
                } catch let modError as ChatModerationError {
                    if let localId {
                        failLocalMessage(localId, reason: modError.localizedDescription)
                    } else {
                        blockedWarning = modError.localizedDescription
                    }
                } catch {
                    if let localId {
                        failLocalMessage(localId, reason: String(localized: "chat.photo.error.failed", defaultValue: "Photo failed: \(error.localizedDescription)"))
                    } else {
                        blockedWarning = String(localized: "chat.photo.error.failed", defaultValue: "Photo failed: \(error.localizedDescription)")
                    }
                }
            }
        }
        .fileImporter(isPresented: $showPdfImporter, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .failure(let error):
                blockedWarning = String(localized: "chat.pdf.error.select", defaultValue: "Could not select PDF: \(error.localizedDescription)")
            case .success(let url):
                let name = url.lastPathComponent
                let localMsg = ChatMessage(text: "", isFromMe: true, timestamp: String(localized: "time.now", defaultValue: "Now"), pdfName: name)
                inFlightIds.insert(localMsg.id)
                thread.messages.append(localMsg)
                store.syncThread(thread)
                Task {
                    do {
                        guard let tid = try await ensureRemoteThreadId() else {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.error.open_thread", defaultValue: "Unable to open chat thread."))
                            return
                        }
                        let pdfData: Data = try await Task.detached(priority: .userInitiated) {
                            let accessed = url.startAccessingSecurityScopedResource()
                            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
                            if let size = values?.fileSize, size > 15 * 1024 * 1024 {
                                throw NSError(domain: "BTDTPDF", code: 413, userInfo: [NSLocalizedDescriptionKey: String(localized: "chat.pdf.error.too_large", defaultValue: "PDF exceeds the 15 MB upload limit.")])
                            }
                            return try Data(contentsOf: url)
                        }.value
                        guard let pdfUrl = try await SupabaseService.shared.uploadChatAttachment(data: pdfData, filename: name, contentType: "application/pdf") else {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.pdf.error.upload", defaultValue: "PDF upload failed."))
                            return
                        }
                        if let idx = thread.messages.firstIndex(where: { $0.id == localMsg.id }) {
                            thread.messages[idx].pdfUrl = pdfUrl
                        }
                        try await SupabaseService.shared.sendChatMessage(threadId: tid, text: "", pdfName: name, pdfUrl: pdfUrl)
                        inFlightIds.remove(localMsg.id)
                        await refreshMessages()
                    } catch let modError as ChatModerationError {
                        failLocalMessage(localMsg.id, reason: modError.localizedDescription)
                    } catch {
                        failLocalMessage(localMsg.id, reason: String(localized: "chat.pdf.error.failed", defaultValue: "PDF failed: \(error.localizedDescription)"))
                    }
                }
            }
        }
        .fullScreenCover(item: $previewImage) { item in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let uiImg = UIImage(data: item.data) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Button {
                    previewImage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(.white, Color.white.opacity(0.25))
                        .padding()
                }
            }
        }
        .alert(String(localized: "chat.safe.alert_title", defaultValue: "Safe Student Protocol"), isPresented: $showSafetyPopup) {
            Button(String(localized: "chat.safe.accept", defaultValue: "I Accept")) {
                store.safeProtocolAccepted = true
            }
            Button(String(localized: "common.no", defaultValue: "No"), role: .cancel) {
                dismiss()
            }
        } message: {
            Text(String(localized: "chat.safe.alert_message", defaultValue: "For your safety, neither mentors nor mentees may share personal phone numbers, emails, or move conversations outside BTDT. BTDT is not responsible for scams or issues that occur off-platform."))
        }
    }
}
