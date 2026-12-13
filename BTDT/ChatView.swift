import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum SafeChatFilter {
    static var liveWarning: String {
        String(localized: "chat.safe.live_warning", defaultValue: "Sharing phone numbers, emails, or off-platform apps is blocked.")
    }
    static var sendBlockedWarning: String {
        String(localized: "chat.safe.send_blocked", defaultValue: "Blocked: Do not share phone numbers, emails, or external apps.")
    }
    static var profanityLiveWarning: String {
        String(localized: "chat.safe.profanity_live_warning", defaultValue: "Please keep chat respectful. Profanity is blocked.")
    }
    static var profanitySendBlockedWarning: String {
        String(localized: "chat.safe.profanity_send_blocked", defaultValue: "Blocked: Please keep chat respectful and avoid profanity.")
    }

    static func liveWarning(for text: String) -> String? {
        if containsPersonalContact(text) { return liveWarning }
        if containsProfanity(text) { return profanityLiveWarning }
        return nil
    }

    static func sendBlockedWarning(for text: String) -> String? {
        if containsPersonalContact(text) { return sendBlockedWarning }
        if containsProfanity(text) { return profanitySendBlockedWarning }
        return nil
    }

    static func containsPersonalContact(_ text: String) -> Bool {
        let lower = text.lowercased()
        let blockedKeywords = ["whatsapp", "telegram", "instagram", "snapchat", "signal", "gmail", "yahoo", "outlook", "http://", "https://", "wa.me/", "t.me/"]
        if blockedKeywords.contains(where: { lower.contains($0) }) { return true }

        // Block spaced email providers and messaging apps (e.g. "g mail", "w h a t s a p p")
        let spacedProviderPatterns = [
            #"\bg\s*m\s*a\s*i\s*l\b"#,
            #"\by\s*a\s*h\s*o\s*o\b"#,
            #"\bo\s*u\s*t\s*l\s*o\s*o\s*k\b"#,
            #"\bh\s*o\s*t\s*m\s*a\s*i\s*l\b"#,
            #"\bi\s*c\s*l\s*o\s*u\s*d\b"#,
            #"\bp\s*r\s*o\s*t\s*o\s*n\s*m\s*a\s*i\s*l\b"#,
            #"\bw\s*h\s*a\s*t\s*s\s*a\s*p\s*p\b"#,
            #"\bt\s*e\s*l\s*e\s*g\s*r\s*a\s*m\b"#,
            #"\bi\s*n\s*s\s*t\s*a\s*g\s*r\s*a\s*m\b"#,
            #"\bs\s*n\s*a\s*p\s*c\s*h\s*a\s*t\b"#
        ]
        if spacedProviderPatterns.contains(where: { lower.range(of: $0, options: .regularExpression) != nil }) {
            return true
        }

        // Block email addresses (e.g. user@domain.com) while allowing standalone '@' like "meet @ mensa"
        let emailPattern = #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
        if text.range(of: emailPattern, options: .regularExpression) != nil { return true }

        // Block obfuscated emails (e.g. "sarthakmalla17 at g mail com", "user [at] domain dot com")
        let obfuscatedEmailWithDot = #"\b[a-z0-9._%+-]+(?:\s*(?:\[\s*dot\s*\]|\(\s*dot\s*\)|\bdot\b|\.)\s*[a-z0-9._%+-]+)*\s*(?:@|\[\s*at\s*\]|\(\s*at\s*\)|\{\s*at\s*\}|\bat\b)\s*[a-z0-9-]+(?:\s+[a-z0-9-]+){0,3}\s*(?:\.|\[\s*dot\s*\]|\(\s*dot\s*\)|\{\s*dot\s*\}|\bdot\b|\bpunkt\b)\s*(?:c\s*o\s*m|n\s*e\s*t|o\s*r\s*g|e\s*d\s*u|g\s*o\s*v|d\s*e|i\s*o|c\s*o|u\s*k|c\s*h|a\s*t|f\s*r|i\s*n|p\s*l|r\s*u|u\s*a|e\s*u|m\s*e|a\s*p\s*p|g\s*g|info|biz)\b"#
        if lower.range(of: obfuscatedEmailWithDot, options: .regularExpression) != nil { return true }

        let obfuscatedEmailNoDot = #"\b[a-z0-9._%+-]{2,}\s*(?:@|\[\s*at\s*\]|\(\s*at\s*\)|\{\s*at\s*\}|\bat\b)\s*[a-z0-9-]+(?:\s+[a-z0-9-]+){0,3}\s+(?:com|net|org|edu|gov|co\s*\.?\s*uk|c\s+o\s+m|n\s+e\s+t|o\s+r\s+g|e\s+d\s+u)\b"#
        if lower.range(of: obfuscatedEmailNoDot, options: .regularExpression) != nil { return true }

        let obfuscatedDomain = #"\b[a-z0-9-]{2,}\s+(?:\[\s*dot\s*\]|\(\s*dot\s*\)|\bdot\b)\s+(?:com|net|org|edu|io|gg|ly|me|de)\b"#
        if lower.range(of: obfuscatedDomain, options: .regularExpression) != nil { return true }

        // Block @handles (e.g. @alex_muc, (@john.doe)) while ignoring clock times like @5pm or @10:30
        let handlePattern = #"(?:^|[\s(\[{,:;])@([A-Za-z0-9_][A-Za-z0-9_.]{1,30})"#
        if let handleRegex = try? NSRegularExpression(pattern: handlePattern) {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in handleRegex.matches(in: text, range: nsRange) {
                if let r = Range(match.range(at: 1), in: text) {
                    let body = String(text[r]).lowercased()
                    let isClockTime = body.range(of: #"^\d{1,2}(?:[:.]\d{2})?(?:am|pm|h|uhr)?$"#, options: .regularExpression) != nil
                    if !isClockTime { return true }
                }
            }
        }

        // Detect links, mailto:, and bare URLs via NSDataDetector + bare domain/shortlink regex
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
           detector.firstMatch(in: text, options: [], range: fullRange) != nil {
            return true
        }
        let bareLinkPattern = #"\b(?:www\.[a-z0-9-]+\.[a-z]{2,24}|(?:instagram\.com|instagr\.am|discord\.gg|discord\.com|bit\.ly|tinyurl\.com|t\.co|linktr\.ee|wa\.me|t\.me|telegram\.me|linkedin\.com|facebook\.com|fb\.com|x\.com|twitter\.com|tiktok\.com|zoom\.us|calendly\.com|meet\.google\.com)(?:/[^\s]*)?|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:com|net|org|io|gg|ly|app|edu|gov|co\.uk)(?:/[^\s]*)?|[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.[a-z]{2,12}/[^\s]+)"#
        if lower.range(of: bareLinkPattern, options: .regularExpression) != nil { return true }

        // Normalize spoken number words (zero-nine, oh) and "plus" so obfuscated numbers (e.g. "7780 eight 55959") are caught
        let phoneNormalized = normalizeSpokenNumbers(lower)
        // Preserve common calendar dates (e.g. 14.10.2026, 2026-10-14, 14 10 2026) so students can discuss arrival dates
        let datePattern = #"\b(?:(?:0?[1-9]|[12]\d|3[01])[\s.\-\/](?:0?[1-9]|1[0-2])[\s.\-\/](?:19|20)\d{2}|(?:19|20)\d{2}[\s.\-\/](?:0?[1-9]|1[0-2])[\s.\-\/](?:0?[1-9]|[12]\d|3[01]))\b"#
        let withoutDates = phoneNormalized.replacingOccurrences(of: datePattern, with: " | ", options: .regularExpression)

        // Match contiguous phone-like sequences (7+ digits, including spaced single digits and mixed digits/words)
        let phoneRegex = #"(?:\+|00)?\d(?:[\s\-().]*\d){6,}"#
        if withoutDates.range(of: phoneRegex, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static let profanityPattern = #"\b(?:fuck(?:er|ers|ing|ed|s)?|shit(?:ty|ting|ted|s|head|heads)?|bitch(?:es|ing|y|ed)?|bastard(?:s)?|asshole(?:s)?|dick(?:head|heads|s)?|cunt(?:s)?|slut(?:s|ty)?|whore(?:s)?|motherfuck(?:er|ers|ing)?|bullshit(?:ting)?|dumbass(?:es)?|jackass(?:es)?|dipshit(?:s)?|piss(?:ed|ing)?|cock(?:s|sucker)?|pussy|retard(?:ed|s)?|faggot(?:s)?|nigger(?:s)?|nigga(?:s)?|wanker(?:s)?|twat(?:s)?|prick(?:s)?|scheiss(?:e)?|arschloch(?:er)?|hurensohn|fotze(?:n)?|wichser(?:n)?|schlampe(?:n)?)\b"#

    static func containsProfanity(_ text: String) -> Bool {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: "ß", with: "ss")

        let leetNormalized = normalizeLeetspeakTokens(folded)
        let collapsed = leetNormalized.replacingOccurrences(of: #"([a-z])\1{2,}"#, with: "$1", options: .regularExpression)
        if leetNormalized.range(of: profanityPattern, options: .regularExpression) != nil ||
           collapsed.range(of: profanityPattern, options: .regularExpression) != nil {
            return true
        }

        // Catch spaced/delimited single-character profanity (e.g. "f u c k", "s.h.1.t", "b-i-t-c-h")
        let spacedRunPattern = #"(?<![a-z0-9])([a-z0-9@$!])(?:[\s.\-_*]+([a-z0-9@$!])){2,}(?![a-z0-9])"#
        if let regex = try? NSRegularExpression(pattern: spacedRunPattern) {
            let nsRange = NSRange(folded.startIndex..<folded.endIndex, in: folded)
            for match in regex.matches(in: folded, range: nsRange) {
                if let range = Range(match.range, in: folded) {
                    let compact = String(folded[range]).filter { $0.isLetter || $0.isNumber || "@$!".contains($0) }
                    let compactLeet = applyLeetspeak(compact)
                    let compactCollapsed = compactLeet.replacingOccurrences(of: #"([a-z])\1{2,}"#, with: "$1", options: .regularExpression)
                    if compactLeet.range(of: profanityPattern, options: .regularExpression) != nil ||
                       compactCollapsed.range(of: profanityPattern, options: .regularExpression) != nil {
                        return true
                    }
                }
            }
        }

        return false
    }

    private static func normalizeSpokenNumbers(_ text: String) -> String {
        var result = text
        let wordToDigit: [(String, String)] = [
            ("zero", "0"), ("one", "1"), ("two", "2"), ("three", "3"), ("four", "4"),
            ("five", "5"), ("six", "6"), ("seven", "7"), ("eight", "8"), ("nine", "9")
        ]
        for (word, digit) in wordToDigit {
            result = result.replacingOccurrences(
                of: "(?:(?<=^)|(?<=[^a-z]))\(word)(?:(?=$)|(?=[^a-z]))",
                with: " \(digit) ",
                options: .regularExpression
            )
        }
        result = result.replacingOccurrences(
            of: #"(?:(?<=^)|(?<=[\s\-().+0-9]))oh(?:(?=$)|(?=[\s\-().+0-9]))"#,
            with: " 0 ",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?:(?<=^)|(?<=[\s(]))plus(?=\s*[0-9])"#,
            with: "+",
            options: .regularExpression
        )
        return result
    }

    private static func normalizeLeetspeakTokens(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"[a-z0-9@$!]+"#) else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let token = String(result[range])
            guard token.contains(where: { $0.isASCII && $0.isLetter }) else { continue }
            result.replaceSubrange(range, with: applyLeetspeak(token))
        }
        return result
    }

    private static func applyLeetspeak(_ token: String) -> String {
        var out = ""
        out.reserveCapacity(token.count)
        for ch in token {
            switch ch {
            case "@", "4": out.append("a")
            case "3": out.append("e")
            case "1", "!": out.append("i")
            case "0": out.append("o")
            case "$", "5": out.append("s")
            case "7": out.append("t")
            default: out.append(ch)
            }
        }
        return out
    }
}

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

private struct RemoteChatImage: View {
    let urlString: String
    let onTap: (Data) -> Void
    @State private var imageData: Data?
    @State private var loadFailed = false

    private func loadImage() async {
        loadFailed = false
        do {
            let data = try await SupabaseService.shared.fetchAuthenticatedData(from: urlString)
            if UIImage(data: data) != nil {
                self.imageData = data
            } else {
                self.loadFailed = true
            }
        } catch {
            self.loadFailed = true
        }
    }

    var body: some View {
        Group {
            if let data = imageData, let uiImg = UIImage(data: data) {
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

private struct ChatThreadBackdrop: View {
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
    }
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
    @State private var isPolling = false
    @State private var inFlightIds: Set<UUID> = []
    @State private var lastChatActivity = Date()
    @FocusState private var inputFocused: Bool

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

    private func refreshMessages() async {
        guard SupabaseConfig.isConfigured, !isPolling, let rid = thread.remoteId else { return }
        isPolling = true
        defer { isPolling = false }
        guard let remote = try? await SupabaseService.shared.fetchMessages(threadId: rid) else { return }
        let uid = SupabaseService.shared.currentUserId
        let existingRemoteIds = Set(thread.messages.compactMap(\.remoteId))
        let remoteIds = Set(remote.map(\.id))
        let hasNewOrChanged = (remoteIds != existingRemoteIds) || (remote.count != thread.messages.filter { $0.remoteId != nil }.count)
        guard hasNewOrChanged else { return }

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
        lastChatActivity = Date()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            thread.messages = merged
        }
        store.syncThread(thread)
        store.markThreadRead(threadId: rid, messageCount: remote.count)
    }

    private func failLocalMessage(_ id: UUID, reason: String) {
        inFlightIds.remove(id)
        thread.messages.removeAll { $0.id == id }
        store.syncThread(thread)
        blockedWarning = reason
    }

    private func containsPersonalContact(_ text: String) -> Bool {
        SafeChatFilter.containsPersonalContact(text)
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
                .animation(.spring(response: 0.36, dampingFraction: 0.82), value: thread.messages.map(\.id))
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: thread.messages.count) { _, _ in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
                }
            }
            .onChange(of: inputFocused) { _, focused in
                guard focused else { return }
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

            let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            HStack(spacing: 8) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(String(localized: "chat.attach.photo", defaultValue: "Photo from Gallery"), systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showPdfImporter = true
                    } label: {
                        Label(String(localized: "chat.attach.pdf", defaultValue: "Attach PDF"), systemImage: "doc.fill")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.crimzon)
                }

                TextField(String(localized: "peers.group_chat.input_placeholder", defaultValue: "Message \(thread.peer.name)..."), text: $draft)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.05))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { inputFocused = true }
                    .onChange(of: draft) { _, newValue in
                        if !newValue.isEmpty { lastChatActivity = Date() }
                        blockedWarning = SafeChatFilter.liveWarning(for: newValue)
                    }
                Button {
                    let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if let warning = SafeChatFilter.sendBlockedWarning(for: trimmed) {
                        blockedWarning = warning
                        return
                    }
                    blockedWarning = nil
                    lastChatActivity = Date()
                    let localMsg = ChatMessage(text: trimmed, isFromMe: true, timestamp: String(localized: "time.now", defaultValue: "Now"))
                    inFlightIds.insert(localMsg.id)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        thread.messages.append(localMsg)
                    }
                    store.syncThread(thread)
                    draft = ""
                    Task {
                        do {
                            guard let tid = try await ensureRemoteThreadId() else {
                                failLocalMessage(localMsg.id, reason: String(localized: "chat.error.open_thread", defaultValue: "Unable to open chat thread."))
                                return
                            }
                            try await SupabaseService.shared.sendChatMessage(threadId: tid, text: trimmed)
                            inFlightIds.remove(localMsg.id)
                            await refreshMessages()
                        } catch {
                            failLocalMessage(localMsg.id, reason: String(localized: "chat.error.send_message", defaultValue: "Failed to send message: \(error.localizedDescription)"))
                        }
                    }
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
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: blockedWarning)
        .background(ChatThreadBackdrop())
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
            await refreshMessages()
            while !Task.isCancelled {
                let isActive = inputFocused || Date().timeIntervalSince(lastChatActivity) < 20
                try? await Task.sleep(for: .seconds(isActive ? 1 : 3))
                if Task.isCancelled { break }
                if store.isInChatThread {
                    await refreshMessages()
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
                            if let size = values?.fileSize, size > 20 * 1024 * 1024 {
                                throw NSError(domain: "BTDTPDF", code: 413, userInfo: [NSLocalizedDescriptionKey: String(localized: "chat.pdf.error.too_large", defaultValue: "PDF exceeds the 20 MB upload limit.")])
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
