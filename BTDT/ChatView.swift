import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        NavigationStack {
            List {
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
                                Text(thread.messages.last?.text ?? "")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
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

    private func containsPersonalContact(_ text: String) -> Bool {
        let lower = text.lowercased()
        let blockedKeywords = ["whatsapp", "telegram", "instagram", "snapchat", "signal", "gmail", "yahoo", "outlook"]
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
                    let threadId = thread.id.uuidString.lowercased()
                    Task { try? await SupabaseService.shared.sendChatMessage(threadId: threadId, text: trimmed) }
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
                }
                selectedPhoto = nil
            }
        }
        .fileImporter(isPresented: $showPdfImporter, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                thread.messages.append(ChatMessage(text: "", isFromMe: true, timestamp: "Now", pdfName: url.lastPathComponent))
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
