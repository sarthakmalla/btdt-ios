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
    let status: String
}

struct MentorRequest: Identifiable {
    let id = UUID()
    var remoteId: String? = nil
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
    @AppStorage("btdt_mentor_verified") var mentorVerified = false
    @AppStorage("btdt_mentor_edu") var mentorEduEmail = ""
    @AppStorage("btdt_mentor_home") var mentorHomeCountry = "India"
    @AppStorage("btdt_mentor_host_country") var mentorHostCountry = "Germany"
    @AppStorage("btdt_mentor_uni") var mentorUniversity = "TU Munich"
    @AppStorage("btdt_mentor_degree") var mentorDegree = "M.Sc. Informatics · Year 2"
    @AppStorage("btdt_mentor_bio") var mentorBio = "Helped 24 incoming students settle in Munich — visa prep, blocked accounts, dorms & TK insurance."
    @AppStorage("btdt_mentor_langs") private var mentorLanguagesRaw = "English,Hindi,German"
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

    @Published var mentorRequests: [MentorRequest] = [
        MentorRequest(studentName: "Priya Deshmukh", route: "India → TU Munich", tier: "€25 Call", topic: "Need help reviewing my TUM transcript & VPD."),
        MentorRequest(studentName: "Karthik Nair", route: "India → TU Munich", tier: "€15 Async", topic: "Which dorm hall is closest to Garching campus?"),
        MentorRequest(studentName: "Riya Verma", route: "India → TU Munich", tier: "€80 Concierge", topic: "Arriving Oct 12 — need airport pickup + TK insurance help.")
    ]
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
        Task {
            try? await SupabaseService.shared.saveProfileDetails(role: role)
        }
    }

    func syncStudentOnboardingToSupabase() {
        Task {
            try? await SupabaseService.shared.saveProfileDetails(
                role: "student",
                homeCountry: homeCountry,
                targetCountry: targetCountry,
                targetUniversity: universityUndecided ? "Undecided" : targetUniversity,
                bio: studentBio
            )
        }
    }

    func syncMentorOnboardingToSupabase() {
        Task {
            try? await SupabaseService.shared.saveProfileDetails(
                role: "mentor",
                homeCountry: mentorHomeCountry,
                targetCountry: mentorHostCountry,
                targetUniversity: mentorUniversity,
                degree: mentorDegree,
                bio: mentorBio,
                languages: Array(mentorLanguages)
            )
        }
    }

    @MainActor
    func loadFromSupabase() async {
        guard SupabaseConfig.isConfigured else { return }
        await SupabaseService.shared.refreshSessionIfNeeded()
        if SupabaseService.shared.currentRole == "admin" {
            self.isAdmin = true
        }
        if let mentors = try? await SupabaseService.shared.fetchApprovedMentors(), !mentors.isEmpty {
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
                    bio: m.bio ?? ""
                )
            }
        }
        if let remoteTasks = try? await SupabaseService.shared.fetchKitTasks(), !remoteTasks.isEmpty {
            self.kitTasks = remoteTasks.map { t in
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
        }
        if let remoteThreads = try? await SupabaseService.shared.fetchChatThreads(), !remoteThreads.isEmpty {
            let uid = SupabaseService.shared.currentUserId
            var loaded: [ChatThread] = []
            for rt in remoteThreads {
                let peerId = rt.student_id == uid ? rt.mentor_id : rt.student_id
                let matchedPeer = self.peers.first(where: { $0.remoteId == peerId }) ?? Peer(
                    remoteId: peerId,
                    name: "BTDT User",
                    degree: "Campus Peer",
                    year: "",
                    languages: ["English"],
                    replyMinutes: 15,
                    aura: 90,
                    isOnline: true,
                    bio: ""
                )
                let msgs = (try? await SupabaseService.shared.fetchMessages(threadId: rt.id)) ?? []
                let mappedMsgs = msgs.map { m in
                    ChatMessage(
                        remoteId: m.id,
                        text: m.text,
                        isFromMe: m.sender_id == uid,
                        timestamp: "Synced",
                        imageUrl: m.image_url,
                        pdfName: m.pdf_name,
                        pdfUrl: m.pdf_url
                    )
                }
                loaded.append(ChatThread(remoteId: rt.id, peer: matchedPeer, messages: mappedMsgs, unread: false))
            }
            if !loaded.isEmpty {
                self.threads = loaded
                self.mentorThreads = loaded
            }
        }
        if let remoteBookings = try? await SupabaseService.shared.fetchBookings(), !remoteBookings.isEmpty {
            let uid = SupabaseService.shared.currentUserId
            self.sessions = remoteBookings.map { b in
                let peerName = self.peers.first(where: { $0.remoteId == b.mentor_id })?.name ?? "Mentor"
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
                    MentorRequest(
                        remoteId: b.id,
                        studentName: "Student \(b.student_id.prefix(6))",
                        route: "\(homeCountry) → \(targetUniversity)",
                        tier: "\(b.tier) (€\(b.price_eur))",
                        topic: b.notes ?? "Session request",
                        status: b.status == "confirmed" ? "accepted" : b.status
                    )
                }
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
        mentorVerified = false
        Task { @MainActor in
            SupabaseService.shared.signOut()
        }
    }

    @Published var peerGroups: [RemotePeerGroup] = []
    @Published var myGroupMemberships: [RemoteGroupMembership] = []

    @Published var peers: [Peer] = [
        Peer(name: "Aarav Sharma", degree: "M.Sc. Informatics", year: "Year 2", languages: ["Hindi", "English", "German"], replyMinutes: 11, aura: 99, isOnline: true, bio: "Helped 24 incoming students settle in Munich."),
        Peer(name: "Ananya Iyer", degree: "M.Sc. Data Engineering", year: "Year 2", languages: ["Tamil", "English", "German"], replyMinutes: 14, aura: 97, isOnline: true, bio: "Happy to review your blocked account & dorm shortlist."),
        Peer(name: "Rohan Kulkarni", degree: "B.Sc. Mechanical Eng.", year: "Year 3", languages: ["Marathi", "Hindi", "English"], replyMinutes: 18, aura: 95, isOnline: false, bio: "Ask me about TUM Garching commute & student jobs.")
    ]

    @Published var threads: [ChatThread] = []
    @Published var mentorThreads: [ChatThread] = []

    @Published var kitTasks: [KitTask] = [
        KitTask(phase: .preArrival, title: "Document & Transcript Checklist", subtitle: "Apostille, VPD & university admission letter", updatedByMentor: "Updated by Aarav Sharma · 2h ago", mentorNote: "For India → TUM, get VPD from uni-assist at least 6 weeks before your VFS slot.", isDone: true),
        KitTask(phase: .preArrival, title: "Proof of Funds / Blocked Account", subtitle: "Expatrio or Coracle setup before visa interview", updatedByMentor: "Updated by Ananya Iyer · Yesterday", mentorNote: "Expatrio Value Package includes TK health insurance + €11,904 blocked account.", isDone: true),
        KitTask(phase: .preArrival, title: "Visa Interview Preparation", subtitle: "Mock Q&A with a senior from your home country", updatedByMentor: "Added by Aarav Sharma", mentorNote: "Bring printed APS certificate + 2 copies of your motivation letter."),
        KitTask(phase: .dayOne, title: "eSIM & Local SIM Network", subtitle: "Activate eSIM before boarding; swap to Telekom/O2", updatedByMentor: "Updated by Rohan Kulkarni", mentorNote: "Aldi Talk or Fraenk works great in Munich Garching campus."),
        KitTask(phase: .dayOne, title: "Airport to Campus Transit Ticket", subtitle: "MVV Deutschlandticket student pass setup", updatedByMentor: "Updated by Aarav Sharma", mentorNote: "Buy the €29 Bavarian Ermäßigungsticket via MVGO app."),
        KitTask(phase: .dayOne, title: "Student Bank Account", subtitle: "N26 / Commerzbank comparison & IBAN activation", updatedByMentor: "Added by Ananya Iyer", mentorNote: "N26 opens in 10 mins with passport + video call."),
        KitTask(phase: .postArrival, title: "Public Health Insurance (TK / AOK)", subtitle: "Mandatory enrollment for university matriculation", updatedByMentor: "Updated by Aarav Sharma", mentorNote: "Upload your TK M10 confirmation directly to TUMonline."),
        KitTask(phase: .postArrival, title: "City Hall Registration (Anmeldung)", subtitle: "Book Bürgerbüro slot within 14 days of arrival", updatedByMentor: "Updated by Rohan Kulkarni", mentorNote: "Refresh the KVR portal at 7:30 AM sharp for same-week slots."),
        KitTask(phase: .postArrival, title: "Residence Permit & Student ID", subtitle: "KVR appointment & TUMcard pickup", updatedByMentor: "Added by Ananya Iyer", mentorNote: "Pick up your TUMcard at Arcisstraße 21 after matriculation.")
    ]

    @Published var sessions: [SessionBooking] = [
        SessionBooking(peerName: "Aarav Sharma", type: "1-on-1 Video Call", dateLabel: "Tomorrow · 18:00 CET", status: "Confirmed"),
        SessionBooking(peerName: "Ananya Iyer", type: "Async Visa Q&A", dateLabel: "Active Thread", status: "In Progress")
    ]

    init() {
        mentorPhotoData = try? Data(contentsOf: photoFileURL)
        studentPhotoData = try? Data(contentsOf: studentPhotoFileURL)
        kitTasks = Self.defaultKitTasks(from: UserDefaults.standard.string(forKey: "btdt_student_home") ?? "India", to: UserDefaults.standard.string(forKey: "btdt_student_target_country") ?? "Germany")
        threads = peers.enumerated().map { idx, peer in
            ChatThread(
                peer: peer,
                messages: [
                    ChatMessage(text: idx == 0 ? "Checked your transcript scan — looks good!" : "Happy to help with \(targetUniversity) prep.", isFromMe: false, timestamp: "9:41 AM")
                ],
                unread: idx == 0
            )
        }

        let mentees = [
            Peer(name: "Priya Deshmukh", degree: "Incoming M.Sc. Informatics", year: "Fall Intake", languages: ["Hindi", "English"], replyMinutes: 5, aura: 92, isOnline: true, bio: "Moving from Pune to Munich."),
            Peer(name: "Karthik Nair", degree: "Incoming B.Sc. Mechanical", year: "Fall Intake", languages: ["Malayalam", "English"], replyMinutes: 8, aura: 90, isOnline: true, bio: "Looking for Garching dorms."),
            Peer(name: "Riya Verma", degree: "Incoming M.Sc. Data Eng.", year: "Fall Intake", languages: ["Hindi", "English"], replyMinutes: 12, aura: 94, isOnline: false, bio: "Arriving Oct 12.")
        ]
        mentorThreads = [
            ChatThread(peer: mentees[0], messages: [
                ChatMessage(text: "Hi! Can I share my TUM transcript & VPD draft before my VFS slot?", isFromMe: false, timestamp: "9:41 AM")
            ], unread: true),
            ChatThread(peer: mentees[1], messages: [
                ChatMessage(text: "Which dorm hall is closest to the Garching campus?", isFromMe: false, timestamp: "Yesterday")
            ], unread: false),
            ChatThread(peer: mentees[2], messages: [
                ChatMessage(text: "I land on Oct 12 at 08:30 — is airport pickup available?", isFromMe: false, timestamp: "Mon")
            ], unread: false)
        ]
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
        kitTasks = saved + Self.defaultKitTasks(from: homeCountry, to: targetCountry)
        Task {
            try? await SupabaseService.shared.upsertKitTask(
                id: task.id.uuidString.lowercased(),
                phase: phase.rawValue,
                title: title,
                subtitle: subtitle,
                mentorNote: note,
                isDone: false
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
