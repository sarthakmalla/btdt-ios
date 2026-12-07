import Foundation
import SwiftUI

struct Peer: Identifiable, Hashable {
    let id = UUID()
    var remoteId: String? = nil
    let name: String
    let degree: String
    let year: String
    let languages: [String]
    let replyMinutes: Int
    let aura: Int
    let isOnline: Bool
    let bio: String
    var homeCountry: String? = nil
    var targetCountry: String? = nil
    var targetUniversity: String? = nil
}

struct ChatMessage: Identifiable, Hashable {
    let id = UUID()
    var remoteId: String? = nil
    let text: String
    let isFromMe: Bool
    let timestamp: String
    var imageData: Data? = nil
    var imageUrl: String? = nil
    var pdfName: String? = nil
    var pdfUrl: String? = nil
}

struct ChatThread: Identifiable, Hashable {
    let id = UUID()
    var remoteId: String? = nil
    let peer: Peer
    var messages: [ChatMessage]
    var unread: Bool

    var lastPreviewText: String {
        guard let last = messages.last else { return "No messages yet" }
        if !last.text.isEmpty { return last.text }
        if let pdf = last.pdfName { return "📄 \(pdf)" }
        if last.imageData != nil || last.imageUrl != nil { return "📷 Photo" }
        return ""
    }
}

struct KitTask: Identifiable, Codable {
    var id = UUID()
    let phase: KitPhase
    let title: String
    let subtitle: String
    var updatedByMentor: String
    var mentorNote: String
    var isDone: Bool = false
    var decision: String = "pending" // "pending", "accepted", "declined"
    var recipientEmail: String = ""
}

enum KitPhase: String, CaseIterable, Codable {
    case preArrival = "1. Pre-Arrival & Applying"
    case essentials = "2. Essentials & Packing"
    case dayOne = "3. Post-Landing Setup"
    case postArrival = "4. Post-Arrival Essentials"
}

struct UniversityOption: Identifiable, Hashable {
    let id: String
    let name: String
    let country: String
}

enum UniversityCatalog {
    static let all: [UniversityOption] = [
        UniversityOption(id: "tum", name: "TU Munich", country: "Germany"),
        UniversityOption(id: "lmu", name: "LMU Munich", country: "Germany"),
        UniversityOption(id: "rwth", name: "RWTH Aachen", country: "Germany"),
        UniversityOption(id: "ethz", name: "ETH Zürich", country: "Switzerland"),
        UniversityOption(id: "epfl", name: "EPFL Lausanne", country: "Switzerland"),
        UniversityOption(id: "oxford", name: "University of Oxford", country: "United Kingdom"),
        UniversityOption(id: "cambridge", name: "University of Cambridge", country: "United Kingdom"),
        UniversityOption(id: "imperial", name: "Imperial College London", country: "United Kingdom"),
        UniversityOption(id: "lse", name: "LSE London", country: "United Kingdom"),
        UniversityOption(id: "edinburgh", name: "University of Edinburgh", country: "United Kingdom"),
        UniversityOption(id: "manchester", name: "University of Manchester", country: "United Kingdom"),
        UniversityOption(id: "mit", name: "MIT", country: "United States"),
        UniversityOption(id: "stanford", name: "Stanford University", country: "United States"),
        UniversityOption(id: "harvard", name: "Harvard University", country: "United States"),
        UniversityOption(id: "columbia", name: "Columbia University", country: "United States"),
        UniversityOption(id: "berkeley", name: "UC Berkeley", country: "United States"),
        UniversityOption(id: "princeton", name: "Princeton University", country: "United States"),
        UniversityOption(id: "yale", name: "Yale University", country: "United States"),
        UniversityOption(id: "asu", name: "Arizona State University", country: "United States"),
        UniversityOption(id: "uoft", name: "University of Toronto", country: "Canada"),
        UniversityOption(id: "mcgill", name: "McGill University", country: "Canada"),
        UniversityOption(id: "ubc", name: "UBC Vancouver", country: "Canada"),
        UniversityOption(id: "melbourne", name: "University of Melbourne", country: "Australia"),
        UniversityOption(id: "delft", name: "TU Delft", country: "Netherlands"),
        UniversityOption(id: "uva", name: "University of Amsterdam", country: "Netherlands"),
        UniversityOption(id: "unibo", name: "University of Bologna", country: "Italy"),
        UniversityOption(id: "tcd", name: "Trinity College Dublin", country: "Ireland"),
        UniversityOption(id: "uwr", name: "University of Wrocław", country: "Poland"),
        UniversityOption(id: "uw", name: "University of Warsaw", country: "Poland"),
        UniversityOption(id: "kuleuven", name: "KU Leuven", country: "Belgium")
    ]

    static let countries: [String] = ["Germany", "United Kingdom", "United States", "Canada", "Switzerland", "Netherlands", "Italy", "Ireland", "Poland", "Australia", "Belgium"]

    static func universities(in country: String) -> [UniversityOption] {
        all.filter { $0.country == country }
    }

    static func assetName(for universityName: String) -> String {
        if let match = all.first(where: { $0.name == universityName }) {
            return "uni_\(match.id)"
        }
        return "uni_tum"
    }

    static func crestCode(for universityName: String) -> String {
        switch universityName {
        case "TU Munich": return "TUM"
        case "LMU Munich": return "LMU"
        case "RWTH Aachen": return "RWTH"
        case "ETH Zürich": return "ETH"
        case "EPFL Lausanne": return "EPFL"
        case "University of Oxford": return "OXF"
        case "University of Cambridge": return "CAM"
        case "Imperial College London": return "IMP"
        case "LSE London": return "LSE"
        case "University of Edinburgh": return "EDIN"
        case "University of Manchester": return "MAN"
        case "MIT": return "MIT"
        case "Stanford University": return "STAN"
        case "Harvard University": return "HARV"
        case "Columbia University": return "COL"
        case "UC Berkeley": return "CAL"
        case "Princeton University": return "PRIN"
        case "Yale University": return "YALE"
        case "Arizona State University": return "ASU"
        case "University of Toronto": return "UofT"
        case "McGill University": return "MCG"
        case "UBC Vancouver": return "UBC"
        case "University of Melbourne": return "MELB"
        case "TU Delft": return "TUD"
        case "University of Amsterdam": return "UvA"
        case "University of Bologna": return "UNIBO"
        case "Trinity College Dublin": return "TCD"
        case "University of Wrocław": return "UWr"
        case "University of Warsaw": return "UW"
        case "KU Leuven": return "KUL"
        default: return "UNI"
        }
    }
}

struct SessionBooking: Identifiable {
    let id = UUID()
    var remoteId: String? = nil
    let peerName: String
    let type: String
    let dateLabel: String
    var status: String
}

struct MentorRequest: Identifiable {
    let id = UUID()
    var remoteId: String? = nil
    var studentId: String? = nil
    let studentName: String
    let route: String
    let tier: String
    let topic: String
    var status: String = "pending"
}

final class BTDTStore: ObservableObject {
    @AppStorage("btdt_signed_in") var isSignedIn = false
    @AppStorage("btdt_is_admin") var isAdmin = false
    @AppStorage("btdt_safe_protocol_accepted") var safeProtocolAccepted = false
    @AppStorage("btdt_user_name") var userName = ""
    @AppStorage("btdt_user_email") var userEmail = ""
    @AppStorage("btdt_user_role") var userRole = ""
    @AppStorage("btdt_account_status") var accountStatus = "pending"
    @AppStorage("btdt_mentor_onboarded") var mentorOnboarded = false
    @AppStorage("btdt_mentor_verified") var mentorVerified = false
    @AppStorage("btdt_mentor_aura") var mentorAura = 0
    @AppStorage("btdt_mentor_edu") var mentorEduEmail = ""
    @AppStorage("btdt_mentor_home") var mentorHomeCountry = "India"
    @AppStorage("btdt_mentor_host_country") var mentorHostCountry = "Germany"
    @AppStorage("btdt_mentor_uni") var mentorUniversity = "TU Munich"
    @AppStorage("btdt_mentor_degree") var mentorDegree = ""
    @AppStorage("btdt_mentor_bio") var mentorBio = ""
    @AppStorage("btdt_mentor_langs") private var mentorLanguagesRaw = "English"
    var mentorLanguages: Set<String> {
        get { Set(mentorLanguagesRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set {
            objectWillChange.send()
            mentorLanguagesRaw = newValue.sorted().joined(separator: ",")
        }
    }
    @Published var mentorPhotoData: Data? = nil
    @AppStorage("btdt_student_home") var homeCountry = "India"
    @AppStorage("btdt_student_target_country") var targetCountry = "Germany"
    @AppStorage("btdt_student_uni") var targetUniversity = "TU Munich"
    @AppStorage("btdt_student_undecided") var universityUndecided = false
    @AppStorage("btdt_student_stage") var studentStage = "Applying"
    @AppStorage("btdt_student_bio") var studentBio = ""
    @AppStorage("btdt_student_onboarded") var studentOnboarded = false
    @Published var studentPhotoData: Data? = nil
    @AppStorage("btdt_student_tab") var selectedTab = 0
    @AppStorage("btdt_mentor_tab") var mentorTab = 0
    @Published var isInChatThread = false

    @Published var mentorRequests: [MentorRequest] = []
    @AppStorage("btdt_accept_async") var acceptAsync = true
    @AppStorage("btdt_accept_calls") var acceptCalls = true
    @AppStorage("btdt_accept_pickup") var acceptPickup = true

    // Mentor Online / Offline & Availability (persisted across restarts)
    @AppStorage("btdt_mentor_online") var isMentorOnline = true
    @AppStorage("btdt_calendar_connected") var calendarConnected = true
    @AppStorage("btdt_available_days") private var availableDaysRaw = "Mon,Tue,Wed,Thu,Fri"
    var availableDays: Set<String> {
        get { Set(availableDaysRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set {
            objectWillChange.send()
            availableDaysRaw = newValue.sorted().joined(separator: ",")
        }
    }
    @AppStorage("btdt_start_ts") private var startTimeTs: Double = (Calendar.current.date(from: DateComponents(hour: 10, minute: 30)) ?? Date()).timeIntervalSince1970
    @AppStorage("btdt_end_ts") private var endTimeTs: Double = (Calendar.current.date(from: DateComponents(hour: 18, minute: 0)) ?? Date()).timeIntervalSince1970
    var mentorStartTime: Date {
        get { Date(timeIntervalSince1970: startTimeTs) }
        set {
            objectWillChange.send()
            startTimeTs = newValue.timeIntervalSince1970
        }
    }
    var mentorEndTime: Date {
        get { Date(timeIntervalSince1970: endTimeTs) }
        set {
            objectWillChange.send()
            endTimeTs = newValue.timeIntervalSince1970
        }
    }
    @AppStorage("btdt_last_online_ts") private var lastOnlineTimestamp: Double = Date().timeIntervalSince1970
    var lastOnlineDate: Date {
        get { Date(timeIntervalSince1970: lastOnlineTimestamp) }
        set {
            objectWillChange.send()
            lastOnlineTimestamp = newValue.timeIntervalSince1970
        }
    }

    private var photoFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("mentor_avatar.jpg")
    }

    func saveMentorPhoto(_ data: Data) {
        mentorPhotoData = data
        try? data.write(to: photoFileURL)
    }

    private var studentPhotoFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("student_avatar.jpg")
    }

    func saveStudentPhoto(_ data: Data) {
        studentPhotoData = data
        try? data.write(to: studentPhotoFileURL)
    }

    var lastSeenLabel: String {
        if isMentorOnline { return "Online now" }
        let mins = max(1, Int(Date().timeIntervalSince(lastOnlineDate) / 60))
        return "Last online \(mins)m ago"
    }

    func formattedAvailabilityForMentee(homeCountry: String) -> String {
        let tzId: String = switch homeCountry {
        case "India": "Asia/Kolkata"
        case "Vietnam": "Asia/Ho_Chi_Minh"
        case "Brazil": "America/Sao_Paulo"
        case "Turkey": "Europe/Istanbul"
        case "Nigeria": "Africa/Lagos"
        case "China": "Asia/Shanghai"
        default: "UTC"
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        fmt.timeZone = TimeZone(identifier: tzId) ?? .current
        return "\(fmt.string(from: mentorStartTime))–\(fmt.string(from: mentorEndTime)) (\(fmt.timeZone.abbreviation() ?? tzId))"
    }

    func completeAuth(name: String, email: String, admin: Bool = false) {
        userName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        userEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        isAdmin = admin
        if admin { mentorVerified = true }
        isSignedIn = true
        Task { await loadFromSupabase() }
    }

    func selectRole(_ role: String) {
        userRole = role
        let roleParam: String? = isAdmin ? nil : role
        Task {
            try? await SupabaseService.shared.saveProfileDetails(role: roleParam)
        }
    }

    func syncStudentOnboardingToSupabase() {
        let customized = kitTasks.filter { $0.isDone || $0.updatedByMentor != "Not updated by mentor yet" }
        kitTasks = Self.mergeKitTasks(existing: customized, origin: homeCountry, destination: targetCountry)
        let roleParam: String? = isAdmin ? nil : "student"
        Task {
            try? await SupabaseService.shared.saveProfileDetails(
                role: roleParam,
                homeCountry: homeCountry,
                targetCountry: targetCountry,
                targetUniversity: universityUndecided ? "Undecided" : targetUniversity,
                bio: studentBio
            )
        }
    }

    func syncMentorOnboardingToSupabase() {
        let roleParam: String? = isAdmin ? nil : "mentor"
        Task {
            try? await SupabaseService.shared.saveProfileDetails(
                role: roleParam,
                homeCountry: mentorHomeCountry,
                targetCountry: mentorHostCountry,
                targetUniversity: mentorUniversity,
                degree: mentorDegree,
                bio: mentorBio,
                languages: Array(mentorLanguages),
                eduEmail: mentorEduEmail.isEmpty ? nil : mentorEduEmail
            )
        }
    }

    @MainActor
    func applyRemoteProfile(_ me: RemoteProfile) {
        if !me.full_name.isEmpty { self.userName = me.full_name }
        if !me.email.isEmpty { self.userEmail = me.email }
        self.accountStatus = me.status
        self.isAdmin = (me.role == "admin")
        let hasCompletedOnboarding = !(me.target_university ?? "").isEmpty
        if me.role == "admin" || me.role == "mentor" || hasCompletedOnboarding {
            self.userRole = me.role
        } else {
            self.userRole = ""
        }
        if let home = me.home_country, !home.isEmpty {
            self.homeCountry = home
            self.mentorHomeCountry = home
        }
        if let tc = me.target_country, !tc.isEmpty {
            self.targetCountry = tc
            self.mentorHostCountry = tc
        }
        if let uni = me.target_university, !uni.isEmpty {
            self.universityUndecided = uni.hasPrefix("Undecided")
            self.targetUniversity = uni
            self.mentorUniversity = uni
            self.studentOnboarded = true
            if me.role == "mentor" { self.mentorOnboarded = true }
        }
        if let deg = me.degree, !deg.isEmpty { self.mentorDegree = deg }
        if let bio = me.bio, !bio.isEmpty {
            self.mentorBio = bio
            self.studentBio = bio
        }
        if let langs = me.languages, !langs.isEmpty {
            self.mentorLanguages = Set(langs)
        }
        if let online = me.is_online { self.isMentorOnline = online }
        if let aura = me.aura { self.mentorAura = aura }
        if let eduV = me.edu_verified, eduV { self.mentorVerified = true }
        if let eduE = me.edu_email, !eduE.isEmpty { self.mentorEduEmail = eduE }
    }

    @MainActor
    func loadFromSupabase() async {
        guard SupabaseConfig.isConfigured else { return }
        await SupabaseService.shared.refreshSessionIfNeeded()
        if let me = try? await SupabaseService.shared.fetchMyProfile() {
            applyRemoteProfile(me)
        } else if SupabaseService.shared.currentRole == "admin" {
            self.isAdmin = true
        }
        if let mentors = try? await SupabaseService.shared.fetchApprovedMentors() {
            self.peers = mentors.map { m in
                Peer(
                    remoteId: m.id,
                    name: m.full_name.isEmpty ? m.email : m.full_name,
                    degree: m.degree ?? "Mentor",
                    year: m.year ?? "",
                    languages: m.languages ?? ["English"],
                    replyMinutes: m.reply_minutes ?? 30,
                    aura: m.aura ?? 90,
                    isOnline: m.is_online ?? false,
                    bio: m.bio ?? "",
                    homeCountry: m.home_country,
                    targetCountry: m.target_country,
                    targetUniversity: m.target_university
                )
            }
        }
        let fetchedTasks = try? await SupabaseService.shared.fetchKitTasks()
        let mappedRemote = (fetchedTasks ?? []).map { t in
            KitTask(
                id: UUID(uuidString: t.id) ?? UUID(),
                phase: KitPhase(rawValue: t.phase) ?? .preArrival,
                title: t.title,
                subtitle: t.subtitle ?? "",
                updatedByMentor: "Synced from Supabase",
                mentorNote: t.mentor_note ?? "",
                isDone: t.is_done,
                decision: t.decision
            )
        }
        if fetchedTasks != nil || !self.homeCountry.isEmpty {
            let localCustom = Self.loadCustomKitTasks()
            self.kitTasks = Self.mergeKitTasks(existing: mappedRemote + localCustom, origin: homeCountry, destination: targetCountry)
        }
        let remoteThreads = (try? await SupabaseService.shared.fetchChatThreads()) ?? []
        let remoteBookings = (try? await SupabaseService.shared.fetchBookings()) ?? []
        let uid = SupabaseService.shared.currentUserId
        let neededIds = remoteThreads.flatMap { [$0.student_id, $0.mentor_id] }
            + remoteBookings.flatMap { [$0.student_id, $0.mentor_id] }
        let profileMap = (try? await SupabaseService.shared.fetchProfilesByIds(neededIds)) ?? [:]

        var loaded: [ChatThread] = []
        for rt in remoteThreads {
            let peerId = rt.student_id == uid ? rt.mentor_id : rt.student_id
            let remotePeer = profileMap[peerId]
            let matchedPeer = self.peers.first(where: { $0.remoteId == peerId }) ?? Peer(
                remoteId: peerId,
                name: remotePeer?.full_name.isEmpty == false ? remotePeer!.full_name : (remotePeer?.email ?? "Campus Peer"),
                degree: remotePeer?.degree ?? "Student",
                year: remotePeer?.year ?? "",
                languages: remotePeer?.languages ?? ["English"],
                replyMinutes: remotePeer?.reply_minutes ?? 15,
                aura: remotePeer?.aura ?? 90,
                isOnline: remotePeer?.is_online ?? false,
                bio: remotePeer?.bio ?? ""
            )
            let msgs = (try? await SupabaseService.shared.fetchMessages(threadId: rt.id)) ?? []
            let mappedMsgs = msgs.map { m in
                ChatMessage(
                    remoteId: m.id,
                    text: m.text,
                    isFromMe: m.sender_id == uid,
                    timestamp: "Live",
                    imageUrl: m.image_url,
                    pdfName: m.pdf_name,
                    pdfUrl: m.pdf_url
                )
            }
            loaded.append(ChatThread(remoteId: rt.id, peer: matchedPeer, messages: mappedMsgs, unread: false))
        }
        self.threads = loaded
        self.mentorThreads = loaded

        self.sessions = remoteBookings.map { b in
            let otherId = b.student_id == uid ? b.mentor_id : b.student_id
            let otherProfile = profileMap[otherId]
            let peerName = self.peers.first(where: { $0.remoteId == otherId })?.name
                ?? (otherProfile?.full_name.isEmpty == false ? otherProfile!.full_name : (otherProfile?.email ?? "Peer"))
            return SessionBooking(
                remoteId: b.id,
                peerName: peerName,
                type: b.tier,
                dateLabel: b.notes?.isEmpty == false ? b.notes! : "Scheduled",
                status: b.status.capitalized
            )
        }
        self.mentorRequests = remoteBookings
            .filter { $0.mentor_id == uid }
            .map { b in
                let student = profileMap[b.student_id]
                let sName = student?.full_name.isEmpty == false ? student!.full_name : (student?.email ?? "Student")
                let sOrigin = student?.home_country?.isEmpty == false ? student!.home_country! : homeCountry
                let sUni = student?.target_university?.isEmpty == false ? student!.target_university! : targetUniversity
                return MentorRequest(
                    remoteId: b.id,
                    studentId: b.student_id,
                    studentName: sName,
                    route: "\(sOrigin) → \(sUni)",
                    tier: "\(b.tier) (€\(b.price_eur))",
                    topic: b.notes ?? "Session request",
                    status: b.status == "confirmed" ? "accepted" : b.status
                )
            }
        if let groups = try? await SupabaseService.shared.fetchPeerGroups() {
            self.peerGroups = groups
        }
        if let memberships = try? await SupabaseService.shared.fetchMyGroupMemberships() {
            self.myGroupMemberships = memberships
        }
    }

    func completeMentorVerification(eduEmail: String) {
        mentorEduEmail = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        mentorVerified = true
    }

    func signOut() {
        isSignedIn = false
        isAdmin = false
        userRole = ""
        accountStatus = "pending"
        studentOnboarded = false
        mentorOnboarded = false
        mentorVerified = false
        studentBio = ""
        mentorBio = ""
        mentorDegree = ""
        mentorEduEmail = ""
        mentorAura = 0
        universityUndecided = false
        selectedTab = 0
        mentorTab = 0
        peers = []
        threads = []
        mentorThreads = []
        sessions = []
        mentorRequests = []
        myGroupMemberships = []
        Task { @MainActor in
            SupabaseService.shared.signOut()
        }
    }

    @Published var peerGroups: [RemotePeerGroup] = []
    @Published var myGroupMemberships: [RemoteGroupMembership] = []

    @Published var peers: [Peer] = []

    @Published var threads: [ChatThread] = []
    @Published var mentorThreads: [ChatThread] = []

    @Published var kitTasks: [KitTask] = []

    @Published var sessions: [SessionBooking] = []

    init() {
        mentorPhotoData = try? Data(contentsOf: photoFileURL)
        studentPhotoData = try? Data(contentsOf: studentPhotoFileURL)
        kitTasks = Self.defaultKitTasks(from: UserDefaults.standard.string(forKey: "btdt_student_home") ?? "India", to: UserDefaults.standard.string(forKey: "btdt_student_target_country") ?? "Germany")
        if isSignedIn {
            Task { await loadFromSupabase() }
        }
    }

    var completedKitCount: Int { kitTasks.filter(\.isDone).count }

    func addMentorChecklistTask(phase: KitPhase, title: String, subtitle: String, note: String, recipientEmail: String = "") {
        let task = KitTask(
            phase: phase,
            title: title,
            subtitle: subtitle,
            updatedByMentor: "Added by \(userName.isEmpty ? "Mentor" : userName) · Just now",
            mentorNote: note,
            isDone: false,
            decision: "pending",
            recipientEmail: recipientEmail
        )
        var saved = Self.loadCustomKitTasks()
        saved.insert(task, at: 0)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: "btdt_custom_kit_tasks")
        }
        let preserved = kitTasks.filter { $0.isDone || $0.updatedByMentor != "Not updated by mentor yet" }
        kitTasks = Self.mergeKitTasks(existing: saved + preserved, origin: homeCountry, destination: targetCountry)
        let targetUid = UUID(uuidString: recipientEmail) != nil ? recipientEmail : nil
        Task {
            try? await SupabaseService.shared.upsertKitTask(
                id: task.id.uuidString.lowercased(),
                phase: phase.rawValue,
                title: title,
                subtitle: subtitle,
                mentorNote: note,
                isDone: false,
                targetUserId: targetUid,
                mentorId: SupabaseService.shared.currentUserId
            )
        }
    }

    static func loadCustomKitTasks() -> [KitTask] {
        guard let data = UserDefaults.standard.data(forKey: "btdt_custom_kit_tasks"),
              let decoded = try? JSONDecoder().decode([KitTask].self, from: data) else {
            return []
        }
        return decoded
    }

    static func mergeKitTasks(existing: [KitTask], origin: String, destination: String) -> [KitTask] {
        let defaults = defaultKitTasks(from: origin, to: destination)
        let defaultTitles = Set(defaults.map { $0.title.lowercased() })
        var byTitle: [String: KitTask] = [:]
        var extraTasks: [KitTask] = []
        var seenExtraTitles: Set<String> = []

        for task in existing {
            let key = task.title.lowercased()
            if defaultTitles.contains(key) {
                if byTitle[key] == nil {
                    byTitle[key] = task
                }
            } else if !seenExtraTitles.contains(key) {
                seenExtraTitles.insert(key)
                extraTasks.append(task)
            }
        }

        let mergedDefaults = defaults.map { byTitle[$0.title.lowercased()] ?? $0 }
        return extraTasks + mergedDefaults
    }

    static func defaultKitTasks(from origin: String, to destination: String) -> [KitTask] {
        let localBank: String
        let registration: String
        let insurance: String
        switch destination {
        case "Poland":
            localBank = "PKO BP / Millennium Bank Account"
            registration = "PESEL & City Address Registration (Meldunek)"
            insurance = "NFZ / Student Health Insurance"
        case "United Kingdom":
            localBank = "Monzo / Starling / Barclays Account"
            registration = "BRP / eVisa & University Enrollment"
            insurance = "NHS GP Registration"
        case "United States":
            localBank = "Chase / Bank of America Student Account"
            registration = "SEVIS / I-20 International Check-In"
            insurance = "University Health Insurance Waiver"
        case "Netherlands":
            localBank = "ING / Bunq / ABN AMRO Account"
            registration = "BSN & Municipality Registration"
            insurance = "Dutch Student Health Insurance"
        default:
            localBank = "Local Student Bank Account"
            registration = "City Hall / Residence Registration"
            insurance = "Public Student Health Insurance"
        }

        return [
            KitTask(phase: .preArrival, title: "Documents to Bring from \(origin)", subtitle: "Passport, offer letter, apostilled transcripts & visa docs", updatedByMentor: "Not updated by mentor yet", mentorNote: "Your mentor will confirm exact originals & copies needed for \(destination).", isDone: false),
            KitTask(phase: .essentials, title: "Essentials & Packing Shopping List", subtitle: "Universal adapter, weather-ready coat, basic meds, unlocked phone", updatedByMentor: "Not updated by mentor yet", mentorNote: "Tailored to \(destination) weather & your budget after your mentor talk.", isDone: false),
            KitTask(phase: .dayOne, title: "eSIM & Local SIM Network", subtitle: "Best local carrier & student data plan in \(destination)", updatedByMentor: "Not updated by mentor yet", mentorNote: "Your mentor will recommend the best SIM & plan for \(destination) after your talk.", isDone: false),
            KitTask(phase: .dayOne, title: "Airport to Campus Transit", subtitle: "Best train/bus pass from airport to campus", updatedByMentor: "Not updated by mentor yet", mentorNote: "Your mentor will share the cheapest transit pass for \(destination).", isDone: false),
            KitTask(phase: .postArrival, title: insurance, subtitle: "Mandatory student coverage in \(destination)", updatedByMentor: "Not updated by mentor yet", mentorNote: "Your mentor will guide you through \(destination) enrollment.", isDone: false),
            KitTask(phase: .postArrival, title: registration, subtitle: "Local address & student permit setup", updatedByMentor: "Not updated by mentor yet", mentorNote: "Required within your first 14 days in \(destination).", isDone: false),
            KitTask(phase: .postArrival, title: localBank, subtitle: "Opening your local student bank account", updatedByMentor: "Not updated by mentor yet", mentorNote: "Your mentor will share which bank has zero student fees in \(destination).", isDone: false)
        ]
    }
}
