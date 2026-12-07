import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        NavigationStack {
            List {
                if store.threads.isEmpty {
                    Text("No messages yet. Message a mentor from the Mentors tab.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach($store.threads) { $thread in
                    NavigationLink(destination: ChatThreadView(thread: $thread)) {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color.crimzon.opacity(0.2))
                                .frame(width: 44, height: 44)
                                .overlay(Text(String(thread.peer.name.prefix(1))).bold().foregroundStyle(Color.crimzon))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(thread.peer.name).font(.headline)
                                    Spacer()
                                    Text(thread.messages.last?.timestamp ?? "9:41 AM")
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
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.selectedTab = 0 } label: { BTDTLogoMark(size: 18) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Label("Safe-Chat", systemImage: "shield.checkered")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.crimzon)
                }
            }
        }
    }
}

private struct RemoteChatImage: View {
    let urlString: String
    let onTap: (Data) -> Void
    @State private var imageData: Data?

    var body: some View {
        Group {
            if let data = imageData, let uiImg = UIImage(data: data) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: 220, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture { onTap(data) }
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.cardSurface)
                    .frame(width: 180, height: 120)
                    .overlay(ProgressView().tint(Color.crimzon))
            }
        }
        .task {
            guard imageData == nil, let url = URL(string: urlString) else { return }
            var req = URLRequest(url: url)
            req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(SupabaseService.shared.accessToken ?? SupabaseConfig.anonKey)", forHTTPHeaderField: "Authorization")
            if let (data, res) = try? await URLSession.shared.data(for: req),
               let http = res as? HTTPURLResponse, http.statusCode < 400 {
                self.imageData = data
            }
        }
    }
}

private struct PreviewImageItem: Identifiable {
    let id = UUID()
    let data: Data
}

struct ChatThreadView: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    @Binding var thread: ChatThread
    @State private var draft = ""
    @State private var showSafetyPopup = false
    @State private var showPhotoPicker = false
    @State private var showPdfImporter = false
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var previewImage: PreviewImageItem? = nil
    @State private var blockedWarning: String? = nil
    @FocusState private var inputFocused: Bool
    private let livePollTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    private func ensureRemoteThreadId() async -> String {
        if let rid = thread.remoteId { return rid }
        if let mentorId = thread.peer.remoteId,
           let created = try? await SupabaseService.shared.createOrGetThread(mentorId: mentorId) {
            thread.remoteId = created.id
            return created.id
        }
        return thread.id.uuidString.lowercased()
    }

    private func refreshMessages() async {
        guard SupabaseConfig.isConfigured, let rid = thread.remoteId else { return }
        guard let remote = try? await SupabaseService.shared.fetchMessages(threadId: rid), !remote.isEmpty else { return }
        guard remote.count != thread.messages.count else { return }
        let uid = SupabaseService.shared.currentUserId
        thread.messages = remote.map { m in
            let existingLocal = thread.messages.first(where: { $0.remoteId == m.id })
            return ChatMessage(
                remoteId: m.id,
                text: m.text,
                isFromMe: m.sender_id == uid,
                timestamp: "Live",
                imageData: existingLocal?.imageData,
                imageUrl: m.image_url,
                pdfName: m.pdf_name,
                pdfUrl: m.pdf_url
            )
        }
    }

    private func containsPersonalContact(_ text: String) -> Bool {
        let lower = text.lowercased()
        let blockedKeywords = ["whatsapp", "telegram", "instagram", "snapchat", "signal", "gmail", "yahoo", "outlook", "http://", "https://", "wa.me/", "t.me/"]
        if blockedKeywords.contains(where: { lower.contains($0) }) { return true }
        if text.contains("@") { return true }
        // Block 7+ consecutive digits or phone-like patterns
        let digitsOnly = text.filter(\.isNumber)
        if digitsOnly.count >= 7 { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(thread.messages) { msg in
                        HStack {
                            if msg.isFromMe { Spacer() }
                            VStack(alignment: msg.isFromMe ? .trailing : .leading, spacing: 6) {
                                if let data = msg.imageData, let uiImg = UIImage(data: data) {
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
                                            .foregroundStyle(.white)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pdf)
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                            Text("PDF Document")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                    }
                                    .padding(10)
                                    .background(msg.isFromMe ? Color.crimzon : Color.cardSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .onTapGesture {
                                        if let urlStr = msg.pdfUrl {
                                            Task {
                                                if let signed = await SupabaseService.shared.signedChatAttachmentURL(from: urlStr) {
                                                    await UIApplication.shared.open(signed)
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    Text(msg.text)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(msg.isFromMe ? Color.crimzon : Color.cardSurface)
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                            }
                            if !msg.isFromMe { Spacer() }
                        }
                    }
                }
                .padding()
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
            }

            HStack(spacing: 8) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Photo from Gallery", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showPdfImporter = true
                    } label: {
                        Label("Attach PDF", systemImage: "doc.fill")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.crimzon)
                }

                TextField("Message \(thread.peer.name)...", text: $draft)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { inputFocused = true }
                    .onChange(of: draft) { _, newValue in
                        if containsPersonalContact(newValue) {
                            blockedWarning = "Sharing phone numbers, emails, or off-platform apps is blocked."
                        } else {
                            blockedWarning = nil
                        }
                    }
                Button {
                    let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if containsPersonalContact(trimmed) {
                        blockedWarning = "Blocked: Do not share phone numbers, emails, or external apps."
                        return
                    }
                    blockedWarning = nil
                    thread.messages.append(ChatMessage(text: trimmed, isFromMe: true, timestamp: "Now"))
                    Task {
                        let tid = await ensureRemoteThreadId()
                        try? await SupabaseService.shared.sendChatMessage(threadId: tid, text: trimmed)
                    }
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.crimzon)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.cardSurface)
            .clipShape(Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .background(AltiqBackground())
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
        }
        .onAppear {
            store.isInChatThread = true
            if !store.safeProtocolAccepted {
                showSafetyPopup = true
            }
            Task {
                _ = await ensureRemoteThreadId()
                await refreshMessages()
            }
        }
        .onReceive(livePollTimer) { _ in
            guard store.isInChatThread else { return }
            Task { await refreshMessages() }
        }
        .onDisappear {
            store.isInChatThread = false
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
        .onChange(of: selectedPhoto) { _, newItem in
            guard let item = newItem else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    thread.messages.append(ChatMessage(text: "", isFromMe: true, timestamp: "Now", imageData: data))
                    let tid = await ensureRemoteThreadId()
                    let imgUrl = try? await SupabaseService.shared.uploadChatAttachment(data: data, filename: "photo.jpg", contentType: "image/jpeg")
                    try? await SupabaseService.shared.sendChatMessage(threadId: tid, text: "", imageUrl: imgUrl)
                }
                selectedPhoto = nil
            }
        }
        .fileImporter(isPresented: $showPdfImporter, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                let name = url.lastPathComponent
                thread.messages.append(ChatMessage(text: "", isFromMe: true, timestamp: "Now", pdfName: name))
                Task {
                    let tid = await ensureRemoteThreadId()
                    var pdfUrl: String? = nil
                    if url.startAccessingSecurityScopedResource() {
                        defer { url.stopAccessingSecurityScopedResource() }
                        if let pdfData = try? Data(contentsOf: url) {
                            pdfUrl = try? await SupabaseService.shared.uploadChatAttachment(data: pdfData, filename: name, contentType: "application/pdf")
                        }
                    }
                    try? await SupabaseService.shared.sendChatMessage(threadId: tid, text: "", pdfName: name, pdfUrl: pdfUrl)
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
        .alert("Safe Student Protocol", isPresented: $showSafetyPopup) {
            Button("I Accept") {
                store.safeProtocolAccepted = true
            }
            Button("No", role: .cancel) {
                dismiss()
            }
        } message: {
            Text("For your safety, neither mentors nor mentees may share personal phone numbers, emails, or move conversations outside BTDT. BTDT is not responsible for scams or issues that occur off-platform.")
        }
    }
}
