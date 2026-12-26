import Foundation
import Combine
import CryptoKit
import SwiftUI

struct Peer: Identifiable, Hashable {
    var id = UUID()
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
    var avatarUrl: String? = nil
    var acceptAsync: Bool = true
    var acceptCalls: Bool = true
    var acceptPickup: Bool = true
    var availableDaysLabel: String? = nil
    var availableStart: String? = nil
    var availableEnd: String? = nil
    var availableTz: String? = nil
    var calendarConnected: Bool = false
}

struct ChatMessage: Identifiable, Hashable {
    var id = UUID()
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
    var id = UUID()
    var remoteId: String? = nil
    let peer: Peer
    var messages: [ChatMessage]
    var unread: Bool
    var isMentorThread: Bool = false

    var lastPreviewText: String {
        guard let last = messages.last else { return String(localized: "chat.preview.no_messages", defaultValue: "No messages yet") }
        if !last.text.isEmpty { return last.text }
        if let pdf = last.pdfName { return "📄 \(pdf)" }
        if last.imageData != nil || last.imageUrl != nil { return String(localized: "chat.preview.photo", defaultValue: "📷 Photo") }
        return ""
    }
}

struct KitTask: Identifiable, Codable, Equatable {
    var id = UUID()
    let phase: KitPhase
    let title: String
    let subtitle: String
    var updatedByMentor: String
    var mentorNote: String
    var isDone: Bool = false
    var recipientEmail: String = ""
    var mentorId: String? = nil
    var isCustom: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, phase, title, subtitle, updatedByMentor, mentorNote, isDone, recipientEmail, mentorId, isCustom
    }

    init(
        id: UUID = UUID(),
        phase: KitPhase,
        title: String,
        subtitle: String,
        updatedByMentor: String,
        mentorNote: String,
        isDone: Bool = false,
        recipientEmail: String = "",
        mentorId: String? = nil,
        isCustom: Bool = false
    ) {
        self.id = id
        self.phase = phase
        self.title = title
        self.subtitle = subtitle
        self.updatedByMentor = updatedByMentor
        self.mentorNote = mentorNote
        self.isDone = isDone
        self.recipientEmail = recipientEmail
        self.mentorId = mentorId
        self.isCustom = isCustom
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        phase = try c.decode(KitPhase.self, forKey: .phase)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        updatedByMentor = try c.decode(String.self, forKey: .updatedByMentor)
        mentorNote = try c.decode(String.self, forKey: .mentorNote)
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        recipientEmail = try c.decodeIfPresent(String.self, forKey: .recipientEmail) ?? ""
        mentorId = try c.decodeIfPresent(String.self, forKey: .mentorId)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
    }
}

enum KitPhase: String, CaseIterable, Codable {
    case preArrival = "1. Pre-Arrival & Applying"
    case essentials = "2. Essentials & Packing"
    case dayOne = "3. Post-Landing Setup"
    case postArrival = "4. Post-Arrival Essentials"

    var localizedTitle: String {
        switch self {
        case .preArrival:
            return String(localized: "kit.phase.pre_arrival", defaultValue: "1. Pre-Arrival & Applying")
        case .essentials:
            return String(localized: "kit.phase.essentials", defaultValue: "2. Essentials & Packing")
        case .dayOne:
            return String(localized: "kit.phase.day_one", defaultValue: "3. Post-Landing Setup")
        case .postArrival:
            return String(localized: "kit.phase.post_arrival", defaultValue: "4. Post-Arrival Essentials")
        }
    }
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

    static func canonicalName(for raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let lower = trimmed.lowercased()
        let aliasMap: [String: String] = [
            "uwr": "University of Wrocław",
            "uni wroclaw": "University of Wrocław",
            "university of wroclaw": "University of Wrocław",
            "tum": "TU Munich",
            "lmu": "LMU Munich",
            "rwth": "RWTH Aachen",
            "eth": "ETH Zürich",
            "ethz": "ETH Zürich",
            "eth zurich": "ETH Zürich",
            "epfl": "EPFL Lausanne",
            "oxf": "University of Oxford",
            "cam": "University of Cambridge",
            "imp": "Imperial College London",
            "lse": "LSE London",
            "edin": "University of Edinburgh",
            "man": "University of Manchester",
            "stan": "Stanford University",
            "harv": "Harvard University",
            "col": "Columbia University",
            "cal": "UC Berkeley",
            "prin": "Princeton University",
            "yale": "Yale University",
            "asu": "Arizona State University",
            "uoft": "University of Toronto",
            "mcg": "McGill University",
            "ubc": "UBC Vancouver",
            "melb": "University of Melbourne",
            "tud": "TU Delft",
            "uva": "University of Amsterdam",
            "unibo": "University of Bologna",
            "tcd": "Trinity College Dublin",
            "uw": "University of Warsaw",
            "kul": "KU Leuven"
        ]
        if let mapped = aliasMap[lower] { return mapped }
        if let match = all.first(where: { $0.id.lowercased() == lower || $0.name.lowercased() == lower }) {
            return match.name
        }
        return trimmed
    }

    static func assetName(for universityName: String) -> String {
        let canonical = canonicalName(for: universityName)
        if let match = all.first(where: { $0.name.caseInsensitiveCompare(canonical) == .orderedSame }) {
            return "uni_\(match.id)"
        }
        return "uni_tum"
    }

    static func crestCode(for universityName: String) -> String {
        switch canonicalName(for: universityName) {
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

struct BookableSlotOption: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let startDate: Date
}

struct SessionBooking: Identifiable, Equatable {
    var id = UUID()
    var remoteId: String? = nil
    var mentorId: String? = nil
    let peerName: String
    let type: String
    let dateLabel: String
    var scheduledAt: Date? = nil
    var topic: String = ""
    var priceEur: Int = 0
    var status: String
}

struct MentorRequest: Identifiable, Equatable {
    var id = UUID()
    var remoteId: String? = nil
    var studentId: String? = nil
    let studentName: String
    let route: String
    let tier: String
    let topic: String
    var slotLabel: String = ""
    var scheduledAt: Date? = nil
    var priceEur: Int = 0
    var status: String = "pending"
}

@MainActor
final class BTDTStore: ObservableObject {
    // Non-authoritative UI hints (session/onboarding/display preferences; overwritten by server profile on load)
    @AppStorage("btdt_signed_in") var isSignedIn = false
    @AppStorage("btdt_safe_protocol_accepted") var safeProtocolAccepted = false
    @AppStorage("btdt_user_name") var userName = ""
    @AppStorage("btdt_user_email") var userEmail = ""
    @AppStorage("btdt_mentor_aura") var mentorAura = 0
    @AppStorage("btdt_mentor_home") var mentorHomeCountry = "India"
    @AppStorage("btdt_mentor_host_country") var mentorHostCountry = "Germany"
    @AppStorage("btdt_mentor_uni") var mentorUniversity = "TU Munich"
    @AppStorage("btdt_mentor_degree") var mentorDegree = ""
    @AppStorage("btdt_mentor_bio") var mentorBio = ""
    @AppStorage("btdt_mentor_langs") private var mentorLanguagesRaw = "English"

    // Authoritative privilege & account state: in-memory only, derived solely from last successful server profile.
    @Published var isAdmin = false
    @Published var userRole = ""
    @Published var accountStatus = "pending"
    @Published var mentorVerified = false
    @Published var mentorOnboarded = false
    @Published var mentorEduEmail = ""
    @Published var profileLoadFailed = false
    var mentorLanguages: Set<String> {
        get { Set(mentorLanguagesRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set {
            objectWillChange.send()
            mentorLanguagesRaw = newValue.sorted().joined(separator: ",")
        }
    }
    @Published var mentorPhotoData: Data? = nil
    @Published var avatarUrl: String? = nil
    @Published var studentIdUrl: String? = nil
    @Published var isProfileLoaded: Bool = false
    private var isLoadingFromSupabase = false
    private var pendingReloadAfterCurrent = false
    private var loadGeneration = 0
    private var cancellables: Set<AnyCancellable> = []
    // Non-authoritative UI hints for student onboarding, tabs, and mentor availability preferences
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
    /// One-shot request to push a specific ChatThreadView; consumed (cleared) by ActiveThreadPush.
    @Published var activeThreadId: UUID? = nil

    @Published var mentorRequests: [MentorRequest] = []
    @AppStorage("btdt_accept_async") var acceptAsync = true
    @AppStorage("btdt_accept_calls") var acceptCalls = true
    @AppStorage("btdt_accept_pickup") var acceptPickup = true

    // Mentor Online / Offline & Availability (persisted across restarts)
    @AppStorage("btdt_mentor_online") var isMentorOnline = true
    @AppStorage("btdt_calendar_connected") var calendarConnected = false
    static let canonicalWeekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static func orderedWeekdays<S: Sequence>(_ days: S) -> [String] where S.Element == String {
        let cleaned = days.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let lowerSet = Set(cleaned.map { $0.lowercased() })
        let ordered = canonicalWeekdays.filter { lowerSet.contains($0.lowercased()) }
        let knownLower = Set(canonicalWeekdays.map { $0.lowercased() })
        let extras = cleaned.filter { !knownLower.contains($0.lowercased()) }
        return ordered + extras
    }

    @AppStorage("btdt_available_days") private var availableDaysRaw = "Mon,Tue,Wed,Thu,Fri"
    var availableDays: Set<String> {
        get { Set(availableDaysRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }) }
        set {
            objectWillChange.send()
            availableDaysRaw = Self.orderedWeekdays(newValue).joined(separator: ",")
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
    @AppStorage("btdt_last_online_ts") private var lastOnlineTimestamp: Double = 0
    var lastOnlineDate: Date? {
        get { lastOnlineTimestamp > 0 ? Date(timeIntervalSince1970: lastOnlineTimestamp) : nil }
        set {
            objectWillChange.send()
            lastOnlineTimestamp = newValue?.timeIntervalSince1970 ?? 0
        }
    }

    private var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    }

    private var photoFileURL: URL {
        documentsDirectory.appendingPathComponent("mentor_avatar.jpg")
    }

    func saveMentorPhoto(_ data: Data) {
        mentorPhotoData = data
        try? data.write(to: photoFileURL)
    }

    private var studentPhotoFileURL: URL {
        documentsDirectory.appendingPathComponent("student_avatar.jpg")
    }

    func saveStudentPhoto(_ data: Data) {
        studentPhotoData = data
        try? data.write(to: studentPhotoFileURL)
    }

    var lastSeenLabel: String? {
        if isMentorOnline { return String(localized: "presence.online_now", defaultValue: "Online now") }
        guard let lastOnlineDate else { return nil }
        let mins = max(1, Int(Date().timeIntervalSince(lastOnlineDate) / 60))
        if mins < 60 { return String(localized: "presence.last_online_minutes", defaultValue: "Last online \(mins)m ago") }
        let hours = mins / 60
        if hours < 24 { return String(localized: "presence.last_online_hours", defaultValue: "Last online \(hours)h ago") }
        return String(localized: "presence.last_online_days", defaultValue: "Last online \(hours / 24)d ago")
    }

    func formattedAvailabilityForMentee(homeCountry: String) -> String {
        let tzId: String = switch homeCountry {
        case "India": "Asia/Kolkata"
        case "Vietnam": "Asia/Ho_Chi_Minh"
        case "Brazil": "America/Sao_Paulo"
        case "Turkey": "Europe/Istanbul"
        case "Nigeria": "Africa/Lagos"
        case "China": "Asia/Shanghai"
        case "Pakistan": "Asia/Karachi"
        case "Bangladesh": "Asia/Dhaka"
        case "Sri Lanka": "Asia/Colombo"
        case "Nepal": "Asia/Kathmandu"
        case "Mexico": "America/Mexico_City"
        case "South Korea": "Asia/Seoul"
        case "Japan": "Asia/Tokyo"
        case "Egypt": "Africa/Cairo"
        case "Colombia": "America/Bogota"
        case "Indonesia": "Asia/Jakarta"
        case "Kenya": "Africa/Nairobi"
        case "Germany", "Poland", "Netherlands", "Switzerland", "Italy", "Belgium", "France", "Spain": "Europe/Berlin"
        case "United Kingdom", "Ireland": "Europe/London"
        case "United States", "Canada": "America/New_York"
        case "Australia": "Australia/Sydney"
        default: TimeZone.current.identifier
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        fmt.timeZone = TimeZone(identifier: tzId) ?? .current
        return "\(fmt.string(from: mentorStartTime))–\(fmt.string(from: mentorEndTime)) (\(fmt.timeZone.abbreviation() ?? tzId))"
    }

    static func formatHHMM(_ date: Date, in tz: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func parseHHMM(_ str: String, in tz: TimeZone = .current, referenceDate: Date = Date()) -> Date? {
        let parts = str.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        var comps = cal.dateComponents([.year, .month, .day], from: referenceDate)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return cal.date(from: comps)
    }

    struct ConvertedAvailabilitySummary {
        let studentLine: String
        let mentorLine: String?
    }

    private static func weekdayAbbrev(_ date: Date, in tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "EEE"
        return f.string(from: date)
    }

    private static func mentorWindowDates(on mentorDayDate: Date, start: String, end: String, mentorTz: TimeZone) -> (Date, Date)? {
        guard let startDate = parseHHMM(start, in: mentorTz, referenceDate: mentorDayDate),
              var endDate = parseHHMM(end, in: mentorTz, referenceDate: mentorDayDate) else { return nil }
        if endDate <= startDate {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = mentorTz
            endDate = cal.date(byAdding: .day, value: 1, to: endDate) ?? endDate
        }
        return (startDate, endDate)
    }

    static func convertedAvailabilitySummary(
        daysLabel: String?,
        start: String?,
        end: String?,
        mentorTzId: String?,
        studentTz: TimeZone = .current,
        referenceDate: Date = Date()
    ) -> ConvertedAvailabilitySummary? {
        guard let start, !start.isEmpty, let end, !end.isEmpty else { return nil }
        let rawDays = (daysLabel ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let mentorDays = orderedWeekdays(rawDays)
        let mentorDaysText = mentorDays.joined(separator: ", ")

        guard let mentorTzId, !mentorTzId.isEmpty, let mentorTz = TimeZone(identifier: mentorTzId) else {
            let line = mentorDaysText.isEmpty
                ? String(localized: "availability.available_no_tz", defaultValue: "Available \(start)–\(end) (time zone not set)")
                : String(localized: "availability.available_days_no_tz", defaultValue: "Available \(mentorDaysText) · \(start)–\(end) (time zone not set)")
            return ConvertedAvailabilitySummary(
                studentLine: line,
                mentorLine: nil
            )
        }

        var mentorCal = Calendar(identifier: .gregorian)
        mentorCal.timeZone = mentorTz
        var studentCal = Calendar(identifier: .gregorian)
        studentCal.timeZone = studentTz

        let allowedLower = Set(mentorDays.map { $0.lowercased() })
        var studentDaysSet: Set<String> = []
        var sampleWindow: (Date, Date)? = nil

        for offset in 0..<7 {
            guard let dayDate = mentorCal.date(byAdding: .day, value: offset, to: referenceDate) else { continue }
            let mDay = weekdayAbbrev(dayDate, in: mentorTz)
            if allowedLower.isEmpty || allowedLower.contains(mDay.lowercased()) {
                guard let win = mentorWindowDates(on: dayDate, start: start, end: end, mentorTz: mentorTz) else { continue }
                if sampleWindow == nil { sampleWindow = win }
                if !allowedLower.isEmpty {
                    studentDaysSet.insert(weekdayAbbrev(win.0, in: studentTz))
                }
            }
        }

        guard let (sStart, sEnd) = sampleWindow else { return nil }
        let sStartStr = formatHHMM(sStart, in: studentTz)
        let sEndStr = formatHHMM(sEnd, in: studentTz)
        let crossesMidnight = !studentCal.isDate(sStart, inSameDayAs: sEnd)
        let nextDaySuffix = String(localized: "availability.next_day_suffix", defaultValue: "(+1d)")
        let sWindow = crossesMidnight ? "\(sStartStr)–\(sEndStr) \(nextDaySuffix)" : "\(sStartStr)–\(sEndStr)"
        let sAbbr = studentTz.abbreviation(for: sStart) ?? studentTz.identifier
        let mAbbr = mentorTz.abbreviation(for: sStart) ?? mentorTz.identifier

        let studentDaysText = orderedWeekdays(studentDaysSet).joined(separator: ", ")
        let studentLine = studentDaysText.isEmpty
            ? String(localized: "availability.your_time", defaultValue: "Your time: \(sWindow) \(sAbbr)")
            : String(localized: "availability.your_time_days", defaultValue: "Your time: \(studentDaysText) · \(sWindow) \(sAbbr)")
        let mentorLine = mentorDaysText.isEmpty
            ? String(localized: "availability.mentor_time", defaultValue: "Mentor's time: \(start)–\(end) \(mAbbr)")
            : String(localized: "availability.mentor_time_days", defaultValue: "Mentor's time: \(mentorDaysText) · \(start)–\(end) \(mAbbr)")
        return ConvertedAvailabilitySummary(
            studentLine: studentLine,
            mentorLine: mentorLine
        )
    }

    private static func freeSubWindows(in window: DateInterval, excluding busy: [DateInterval], minDuration: TimeInterval = 1800) -> [DateInterval] {
        guard !busy.isEmpty else { return [window] }
        var remaining = [window]
        for block in busy {
            var next: [DateInterval] = []
            for seg in remaining {
                if block.end <= seg.start || block.start >= seg.end {
                    next.append(seg)
                } else {
                    if block.start > seg.start {
                        next.append(DateInterval(start: seg.start, end: block.start))
                    }
                    if block.end < seg.end {
                        next.append(DateInterval(start: block.end, end: seg.end))
                    }
                }
            }
            remaining = next
        }
        return remaining.filter { $0.duration >= minDuration }
    }

    static func formatScheduledSlot(_ date: Date, in tz: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "EEE, d MMM · HH:mm"
        let abbr = tz.abbreviation(for: date) ?? tz.identifier
        return "\(f.string(from: date)) \(abbr)"
    }

    static func formatTierWithPrice(tier: String, priceEur: Int) -> String {
        priceEur > 0 ? "\(tier) (€\(priceEur))" : String(localized: "booking.tier_free_beta", defaultValue: "\(tier) · Free (Beta)")
    }

    static func upcomingSlotOptions(
        daysLabel: String?,
        start: String?,
        end: String?,
        mentorTzId: String?,
        studentTz: TimeZone = .current,
        referenceDate: Date = Date(),
        limit: Int = 2,
        busyIntervals: [DateInterval] = []
    ) -> [BookableSlotOption] {
        let allowedDays = Set(
            (daysLabel ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        let hasWindow = (start?.isEmpty == false) && (end?.isEmpty == false)
        let mentorTz: TimeZone? = {
            guard let id = mentorTzId, !id.isEmpty else { return nil }
            return TimeZone(identifier: id)
        }()

        var picked: [BookableSlotOption] = []
        if hasWindow, let start, let end, let mentorTz {
            var mentorCal = Calendar(identifier: .gregorian)
            mentorCal.timeZone = mentorTz
            var studentCal = Calendar(identifier: .gregorian)
            studentCal.timeZone = studentTz
            for offset in 1...14 where picked.count < limit {
                guard let dayDate = mentorCal.date(byAdding: .day, value: offset, to: referenceDate) else { continue }
                let mDay = weekdayAbbrev(dayDate, in: mentorTz)
                guard allowedDays.isEmpty || allowedDays.contains(mDay.lowercased()) else { continue }
                guard let (rawStart, rawEnd) = mentorWindowDates(on: dayDate, start: start, end: end, mentorTz: mentorTz) else { continue }
                let freeWindows = freeSubWindows(in: DateInterval(start: rawStart, end: rawEnd), excluding: busyIntervals)
                guard let best = freeWindows.max(by: { $0.duration < $1.duration }) else { continue }
                let sStart = best.start
                let sEnd = best.end
                let sStartDay = weekdayAbbrev(sStart, in: studentTz)
                let sEndDay = weekdayAbbrev(sEnd, in: studentTz)
                let sStartStr = formatHHMM(sStart, in: studentTz)
                let sEndStr = formatHHMM(sEnd, in: studentTz)
                let mStartStr = formatHHMM(sStart, in: mentorTz)
                let mEndStr = formatHHMM(sEnd, in: mentorTz)
                let sAbbr = studentTz.abbreviation(for: sStart) ?? studentTz.identifier
                let mAbbr = mentorTz.abbreviation(for: sStart) ?? mentorTz.identifier
                let studentPart = studentCal.isDate(sStart, inSameDayAs: sEnd)
                    ? "\(sStartDay) · \(sStartStr)–\(sEndStr) \(sAbbr)"
                    : "\(sStartDay) \(sStartStr)–\(sEndDay) \(sEndStr) \(sAbbr)"
                let mentorPart = sStartDay == mDay
                    ? "\(mStartStr)–\(mEndStr) \(mAbbr)"
                    : "\(mDay) \(mStartStr)–\(mEndStr) \(mAbbr)"
                picked.append(BookableSlotOption(
                    label: "\(studentPart) (Mentor: \(mentorPart))",
                    startDate: sStart
                ))
            }
        } else {
            var studentCal = Calendar(identifier: .gregorian)
            studentCal.timeZone = studentTz
            for offset in 1...7 where picked.count < limit {
                guard let dayDate = studentCal.date(byAdding: .day, value: offset, to: referenceDate) else { continue }
                let dayName = weekdayAbbrev(dayDate, in: studentTz)
                guard allowedDays.isEmpty || allowedDays.contains(dayName.lowercased()) else { continue }
                let fallbackHHMM = (hasWindow ? start : nil) ?? (picked.isEmpty ? "10:00" : "17:00")
                let slotStart = parseHHMM(fallbackHHMM, in: studentTz, referenceDate: dayDate) ?? dayDate
                let label: String
                if hasWindow, let start, let end {
                    let sAbbr = studentTz.abbreviation(for: slotStart) ?? studentTz.identifier
                    label = "\(dayName) · \(start)–\(end) \(sAbbr)"
                } else {
                    label = formatScheduledSlot(slotStart, in: studentTz)
                }
                picked.append(BookableSlotOption(label: label, startDate: slotStart))
            }
        }

        if picked.isEmpty {
            var studentCal = Calendar(identifier: .gregorian)
            studentCal.timeZone = studentTz
            for (offset, hhmm) in [(1, "10:00"), (2, "17:00")] {
                if let dayDate = studentCal.date(byAdding: .day, value: offset, to: referenceDate) {
                    let slotStart = parseHHMM(hhmm, in: studentTz, referenceDate: dayDate) ?? dayDate
                    picked.append(BookableSlotOption(
                        label: formatScheduledSlot(slotStart, in: studentTz),
                        startDate: slotStart
                    ))
                }
            }
        }
        return picked
    }

    static func convertedUpcomingSlots(
        daysLabel: String?,
        start: String?,
        end: String?,
        mentorTzId: String?,
        studentTz: TimeZone = .current,
        referenceDate: Date = Date(),
        limit: Int = 2,
        busyIntervals: [DateInterval] = []
    ) -> [String] {
        upcomingSlotOptions(
            daysLabel: daysLabel,
            start: start,
            end: end,
            mentorTzId: mentorTzId,
            studentTz: studentTz,
            referenceDate: referenceDate,
            limit: limit,
            busyIntervals: busyIntervals
        ).map(\.label)
    }

    private static let isoFracFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasicFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let displayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func parseISO8601(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        return isoFracFormatter.date(from: iso) ?? isoBasicFormatter.date(from: iso)
    }

    static func iso8601String(from date: Date) -> String {
        isoFracFormatter.string(from: date)
    }

    static func formatMessageTimestamp(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return String(localized: "time.now", defaultValue: "Now") }
        if let d = parseISO8601(iso) {
            return displayTimeFormatter.string(from: d)
        }
        return String(localized: "time.live", defaultValue: "Live")
    }

    static func deterministicUUID(seed: String) -> UUID {
        let hash = Array(SHA256.hash(data: Data(seed.utf8)))
        var b = Array(hash.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    func completeAuth(name: String, email: String, admin _: Bool = false) {
        userName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        userEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        profileLoadFailed = false
        if !SupabaseConfig.isConfigured {
            isProfileLoaded = true
        }
        isSignedIn = true
        Task { await loadFromSupabase() }
    }

    func selectRole(_ role: String) async throws {
        // Defer persisting role = "mentor" until MentorVerifyView submits so Back never loops.
        if role != "mentor" {
            let roleParam: String? = isAdmin ? nil : role
            try await SupabaseService.shared.saveProfileDetails(role: roleParam)
        }
        mentorOnboarded = false
        userRole = role
    }

    func syncStudentOnboardingToSupabase(
        homeCountry: String? = nil,
        targetCountry: String? = nil,
        universityUndecided: Bool? = nil,
        targetUniversity: String? = nil,
        studentStage: String? = nil,
        studentBio: String? = nil
    ) async throws {
        let nextHome = homeCountry ?? self.homeCountry
        let nextCountry = targetCountry ?? self.targetCountry
        let nextUndecided = universityUndecided ?? self.universityUndecided
        let nextUni = targetUniversity ?? self.targetUniversity
        let nextStage = studentStage ?? self.studentStage
        let nextBio = studentBio ?? self.studentBio
        // Client-side UX cap only; Postgres profiles_bio_max_len_chk is the server authority.
        try SupabaseService.validateMaxLength(nextBio, max: SupabaseService.ClientInputLimits.profileBio, fieldName: "Bio")
        let uniPayload = nextUndecided ? "Undecided (\(nextCountry))" : nextUni
        let roleParam: String? = isAdmin ? nil : "student"
        try await SupabaseService.shared.saveProfileDetails(
            role: roleParam,
            homeCountry: nextHome,
            targetCountry: nextCountry,
            targetUniversity: uniPayload,
            bio: nextBio,
            studentStage: nextStage
        )
        self.homeCountry = nextHome
        self.targetCountry = nextCountry
        self.universityUndecided = nextUndecided
        self.targetUniversity = uniPayload
        self.studentStage = nextStage
        self.studentBio = nextBio
        let customized = kitTasks.filter { $0.isDone || $0.isCustom || $0.mentorId != nil }
        self.kitTasks = Self.mergeKitTasks(existing: customized, origin: nextHome, destination: nextCountry, userId: SupabaseService.shared.currentUserId ?? "local")
        self.studentOnboarded = true
    }

    func syncMentorOnboardingToSupabase() async throws {
        // Client-side UX cap only; Postgres profiles_bio_max_len_chk is the server authority.
        try SupabaseService.validateMaxLength(mentorBio, max: SupabaseService.ClientInputLimits.profileBio, fieldName: "Bio")
        let roleParam: String? = isAdmin ? nil : "mentor"
        try await SupabaseService.shared.saveProfileDetails(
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

    func syncMentorSettingsToSupabase() async throws {
        try await SupabaseService.shared.saveProfileDetails(
            isOnline: isMentorOnline,
            lastOnlineAt: (!isMentorOnline ? lastOnlineDate.map { Self.iso8601String(from: $0) } : nil),
            acceptAsync: acceptAsync,
            acceptCalls: acceptCalls,
            acceptPickup: acceptPickup,
            availableDays: Self.orderedWeekdays(availableDays),
            availableStart: Self.formatHHMM(mentorStartTime),
            availableEnd: Self.formatHHMM(mentorEndTime),
            availableTz: TimeZone.current.identifier,
            calendarConnected: calendarConnected
        )
    }

    private func setIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BTDTStore, T>, _ newValue: T) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }

    func applyRemoteProfile(_ me: RemoteProfile) {
        if !me.full_name.isEmpty { setIfChanged(\.userName, me.full_name) }
        if let email = me.email, !email.isEmpty { setIfChanged(\.userEmail, email) }
        setIfChanged(\.accountStatus, me.status)
        setIfChanged(\.isAdmin, me.role == "admin" && me.status == "approved")
        setIfChanged(\.profileLoadFailed, false)
        setIfChanged(\.avatarUrl, me.avatar_url)
        setIfChanged(\.studentIdUrl, me.student_id_url)
        let hasStudentOnboarding = !(me.target_university ?? "").isEmpty
        let hasMentorDetails = !(me.degree ?? "").isEmpty
            && (!(me.edu_email ?? "").isEmpty || !(me.student_id_url ?? "").isEmpty)
        if me.role == "admin" {
            setIfChanged(\.userRole, me.status == "approved" ? "admin" : "")
            setIfChanged(\.mentorOnboarded, false)
        } else if me.role == "mentor" {
            setIfChanged(\.userRole, "mentor")
            setIfChanged(\.mentorOnboarded, hasMentorDetails && hasStudentOnboarding)
        } else if hasStudentOnboarding {
            setIfChanged(\.userRole, me.role)
            setIfChanged(\.mentorOnboarded, false)
        } else {
            setIfChanged(\.mentorOnboarded, false)
            if self.userRole != "mentor" && self.userRole != "student" {
                setIfChanged(\.userRole, "")
            }
        }
        if let home = me.home_country, !home.isEmpty {
            setIfChanged(\.homeCountry, home)
            setIfChanged(\.mentorHomeCountry, home)
        }
        if let tc = me.target_country, !tc.isEmpty {
            setIfChanged(\.targetCountry, tc)
            setIfChanged(\.mentorHostCountry, tc)
        }
        if let uni = me.target_university, !uni.isEmpty {
            let undecided = (uni == "Undecided" || uni.hasPrefix("Undecided"))
            setIfChanged(\.universityUndecided, undecided)
            let canonicalUni = UniversityCatalog.canonicalName(for: uni)
            setIfChanged(\.targetUniversity, undecided ? "Undecided (\(self.targetCountry))" : canonicalUni)
            if !undecided { setIfChanged(\.mentorUniversity, canonicalUni) }
            setIfChanged(\.studentOnboarded, true)
        }
        if let stage = me.student_stage, !stage.isEmpty { setIfChanged(\.studentStage, stage) }
        if let deg = me.degree, !deg.isEmpty { setIfChanged(\.mentorDegree, deg) }
        if let bio = me.bio, !bio.isEmpty {
            setIfChanged(\.mentorBio, bio)
            setIfChanged(\.studentBio, bio)
        }
        if let langs = me.languages, !langs.isEmpty {
            setIfChanged(\.mentorLanguages, Set(langs))
        }
        if let online = me.is_online { setIfChanged(\.isMentorOnline, online) }
        setIfChanged(\.lastOnlineDate, Self.parseISO8601(me.last_online_at))
        if let aura = me.aura { setIfChanged(\.mentorAura, aura) }
        setIfChanged(\.mentorVerified, me.edu_verified ?? false)
        setIfChanged(\.mentorEduEmail, (me.edu_email ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        if let aAsync = me.accept_async { setIfChanged(\.acceptAsync, aAsync) }
        if let aCalls = me.accept_calls { setIfChanged(\.acceptCalls, aCalls) }
        if let aPickup = me.accept_pickup { setIfChanged(\.acceptPickup, aPickup) }
        if let days = me.available_days, !days.isEmpty { setIfChanged(\.availableDays, Set(days)) }
        let savedTz = me.available_tz.flatMap(TimeZone.init(identifier:)) ?? .current
        if let sStr = me.available_start, let d = Self.parseHHMM(sStr, in: savedTz) { setIfChanged(\.mentorStartTime, d) }
        if let eStr = me.available_end, let d = Self.parseHHMM(eStr, in: savedTz) { setIfChanged(\.mentorEndTime, d) }
        if let cal = me.calendar_connected { setIfChanged(\.calendarConnected, cal) }
    }

    private func seenCountsMap() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: "btdt_thread_seen_counts") as? [String: Int] ?? [:]
    }

    func markThreadRead(threadId: String?, messageCount: Int) {
        if let idx = threads.firstIndex(where: { $0.remoteId == threadId }), threads[idx].unread {
            threads[idx].unread = false
        }
        if let idx = mentorThreads.firstIndex(where: { $0.remoteId == threadId }), mentorThreads[idx].unread {
            mentorThreads[idx].unread = false
        }
        guard let threadId else { return }
        var map = seenCountsMap()
        if map[threadId] != messageCount {
            map[threadId] = messageCount
            UserDefaults.standard.set(map, forKey: "btdt_thread_seen_counts")
        }
    }

    func syncThread(_ updated: ChatThread) {
        if let idx = threads.firstIndex(where: { $0.id == updated.id || ($0.remoteId != nil && $0.remoteId == updated.remoteId) }),
           threads[idx] != updated {
            threads[idx] = updated
        }
        if let idx = mentorThreads.firstIndex(where: { $0.id == updated.id || ($0.remoteId != nil && $0.remoteId == updated.remoteId) }),
           mentorThreads[idx] != updated {
            mentorThreads[idx] = updated
        }
    }

    func loadFromSupabase() async {
        guard SupabaseConfig.isConfigured else {
            setIfChanged(\.isProfileLoaded, true)
            return
        }
        if isLoadingFromSupabase {
            pendingReloadAfterCurrent = true
            while isLoadingFromSupabase && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            return
        }
        isLoadingFromSupabase = true
        if !isProfileLoaded {
            setIfChanged(\.profileLoadFailed, false)
        }
        defer {
            isLoadingFromSupabase = false
        }
        repeat {
            pendingReloadAfterCurrent = false
            await performLoadFromSupabase()
        } while pendingReloadAfterCurrent && isSignedIn && !Task.isCancelled
    }

    private func performLoadFromSupabase() async {
        let gen = loadGeneration
        guard isSignedIn else { return }
        let preRefreshUid = SupabaseService.shared.currentUserId
        _ = await SupabaseService.shared.refreshSessionIfNeeded()
        guard SupabaseService.shared.hasActiveSession else {
            self.signOut(clearingUserId: preRefreshUid)
            return
        }
        guard isSignedIn, loadGeneration == gen else { return }
        let sessionUid = SupabaseService.shared.currentUserId

        if let me = try? await SupabaseService.shared.fetchMyProfile() {
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            applyRemoteProfile(me)
            setIfChanged(\.isProfileLoaded, true)
        } else {
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            if !isProfileLoaded {
                setIfChanged(\.profileLoadFailed, true)
            }
            return
        }
        if let mentors = try? await SupabaseService.shared.fetchApprovedMentors() {
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            let nextPeers = mentors.map { m in
                let days = Self.orderedWeekdays(m.available_days ?? ["Mon", "Tue", "Wed", "Thu", "Fri"]).joined(separator: ", ")
                return Peer(
                    id: UUID(uuidString: m.id) ?? Self.deterministicUUID(seed: "peer:\(m.id)"),
                    remoteId: m.id,
                    name: m.full_name.isEmpty ? (m.email ?? "") : m.full_name,
                    degree: m.degree ?? "Mentor",
                    year: m.year ?? "",
                    languages: m.languages ?? ["English"],
                    replyMinutes: m.reply_minutes ?? 30,
                    aura: m.aura ?? 90,
                    isOnline: m.is_online ?? false,
                    bio: m.bio ?? "",
                    homeCountry: m.home_country,
                    targetCountry: m.target_country,
                    targetUniversity: m.target_university,
                    avatarUrl: m.avatar_url,
                    acceptAsync: m.accept_async ?? true,
                    acceptCalls: m.accept_calls ?? true,
                    acceptPickup: m.accept_pickup ?? true,
                    availableDaysLabel: days.isEmpty ? nil : days,
                    availableStart: m.available_start,
                    availableEnd: m.available_end,
                    availableTz: m.available_tz,
                    calendarConnected: m.calendar_connected ?? false
                )
            }
            setIfChanged(\.peers, nextPeers)
        }
        let uid = SupabaseService.shared.currentUserId
        let fetchedTasks = try? await SupabaseService.shared.fetchKitTasks()
        guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
        let defaultTitles = Set(Self.defaultKitTasks(from: self.homeCountry, to: self.targetCountry, userId: uid ?? "local").map { $0.title.lowercased() })
        let anyDefaultIds = Self.allDefaultKitTaskIds(userId: uid ?? "local")
        let mappedRemote = (fetchedTasks ?? []).map { t -> KitTask in
            let isCustomTask = !defaultTitles.contains(t.title.lowercased()) && !anyDefaultIds.contains(UUID(uuidString: t.id) ?? UUID())
            let originLabel: String
            if t.mentor_id?.isEmpty == false {
                originLabel = "Added by mentor"
            } else if isCustomTask {
                originLabel = "Added by you"
            } else {
                originLabel = "Default checklist item"
            }
            return KitTask(
                id: UUID(uuidString: t.id) ?? Self.deterministicUUID(seed: "kit:\(t.id)"),
                phase: KitPhase(rawValue: t.phase) ?? .preArrival,
                title: t.title,
                subtitle: t.subtitle ?? "",
                updatedByMentor: originLabel,
                mentorNote: t.mentor_note ?? "",
                isDone: t.is_done,
                mentorId: t.mentor_id,
                isCustom: isCustomTask
            )
        }
        if fetchedTasks != nil {
            // Server is the source of truth: replace (not union) the local cache.
            let nextKitTasks = Self.mergeKitTasks(existing: mappedRemote, origin: homeCountry, destination: targetCountry, userId: uid ?? "local")
            if self.kitTasks != nextKitTasks {
                self.kitTasks = nextKitTasks
                saveCustomKitTasks(self.kitTasks, for: uid)
            }
        } else if !self.homeCountry.isEmpty {
            let localCustom = Self.loadCustomKitTasks(for: uid)
            let nextKitTasks = Self.mergeKitTasks(existing: localCustom, origin: homeCountry, destination: targetCountry, userId: uid ?? "local")
            setIfChanged(\.kitTasks, nextKitTasks)
        }
        let remoteThreads = (try? await SupabaseService.shared.fetchChatThreads()) ?? []
        let remoteBookings = (try? await SupabaseService.shared.fetchBookings()) ?? []
        let remoteMentorTasks = (self.userRole == "mentor" || self.isAdmin)
            ? ((try? await SupabaseService.shared.fetchMentorAssignedTasks()) ?? [])
            : []
        let neededIds = remoteThreads.flatMap { [$0.student_id, $0.mentor_id] }
            + remoteBookings.flatMap { [$0.student_id, $0.mentor_id] }
            + remoteMentorTasks.map(\.user_id)
        let profileMap = (try? await SupabaseService.shared.fetchProfilesByIds(neededIds)) ?? [:]
        guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
        let seenMap = seenCountsMap()

        var loaded: [ChatThread] = []
        for rt in remoteThreads {
            let peerId = rt.student_id == uid ? rt.mentor_id : rt.student_id
            let remotePeer = profileMap[peerId]
            let matchedPeer = self.peers.first(where: { $0.remoteId == peerId }) ?? Peer(
                id: UUID(uuidString: peerId) ?? Self.deterministicUUID(seed: "peer:\(peerId)"),
                remoteId: peerId,
                name: (remotePeer?.full_name.isEmpty == false ? remotePeer?.full_name : nil) ?? remotePeer?.email ?? "Campus Peer",
                degree: (remotePeer?.degree?.isEmpty == false ? remotePeer?.degree : nil) ?? "Student",
                year: remotePeer?.year ?? "",
                languages: remotePeer?.languages ?? ["English"],
                replyMinutes: remotePeer?.reply_minutes ?? 15,
                aura: remotePeer?.aura ?? 90,
                isOnline: remotePeer?.is_online ?? false,
                bio: remotePeer?.bio ?? "",
                homeCountry: remotePeer?.home_country,
                targetCountry: remotePeer?.target_country,
                targetUniversity: remotePeer?.target_university,
                avatarUrl: remotePeer?.avatar_url
            )
            let existingMsgs = self.threads.first(where: { $0.remoteId == rt.id })?.messages ?? []
            let msgs = (try? await SupabaseService.shared.fetchMessages(threadId: rt.id)) ?? []
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            let mappedMsgs = msgs.map { m in
                let existingLocal = existingMsgs.first(where: { $0.remoteId == m.id })
                return ChatMessage(
                    id: UUID(uuidString: m.id) ?? Self.deterministicUUID(seed: "msg:\(m.id)"),
                    remoteId: m.id,
                    text: m.text,
                    isFromMe: m.sender_id == uid,
                    timestamp: Self.formatMessageTimestamp(m.created_at),
                    imageData: existingLocal?.imageData,
                    imageUrl: m.image_url,
                    pdfName: m.pdf_name,
                    pdfUrl: m.pdf_url
                )
            }
            let lastSeen = seenMap[rt.id] ?? 0
            let isUnread = mappedMsgs.count > lastSeen && (mappedMsgs.last?.isFromMe == false)
            loaded.append(ChatThread(
                id: UUID(uuidString: rt.id) ?? Self.deterministicUUID(seed: "thread:\(rt.id)"),
                remoteId: rt.id,
                peer: matchedPeer,
                messages: mappedMsgs,
                unread: isUnread,
                isMentorThread: (rt.mentor_id == uid)
            ))
        }
        guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
        // Deduplicate reversed duplicate threads for the same peer without dropping any thread that has messages.
        let expectMentor = (self.userRole == "mentor")
        var groupedByPeer: [String: [ChatThread]] = [:]
        var peerOrder: [String] = []
        for t in loaded {
            let key = t.peer.remoteId ?? t.id.uuidString
            if groupedByPeer[key] == nil { peerOrder.append(key) }
            groupedByPeer[key, default: []].append(t)
        }
        var deduped: [ChatThread] = []
        for key in peerOrder {
            let group = groupedByPeer[key] ?? []
            if group.count <= 1 {
                deduped.append(contentsOf: group)
            } else {
                let nonEmpty = group.filter { !$0.messages.isEmpty }
                if !nonEmpty.isEmpty {
                    deduped.append(contentsOf: nonEmpty)
                } else if let roleMatched = group.first(where: { $0.isMentorThread == expectMentor }) {
                    deduped.append(roleMatched)
                } else if let first = group.first {
                    deduped.append(first)
                }
            }
        }
        setIfChanged(\.threads, deduped)
        setIfChanged(\.mentorThreads, deduped.filter { $0.isMentorThread || (expectMentor && !$0.messages.isEmpty) })

        let nextSessions = remoteBookings
            .filter { $0.student_id == uid }
            .map { b in
                let otherProfile = profileMap[b.mentor_id]
                let peerName = self.peers.first(where: { $0.remoteId == b.mentor_id })?.name
                    ?? (otherProfile?.full_name.isEmpty == false ? otherProfile!.full_name : (otherProfile?.email ?? "Peer"))
                let parsedDate = Self.parseISO8601(b.scheduled_at)
                let cleanSlot = b.slot_label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let cleanNotes = b.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let isStructuredRow = !cleanSlot.isEmpty || parsedDate != nil
                let resolvedDateLabel: String
                if let parsedDate, !cleanSlot.isEmpty, cleanSlot != Self.formatScheduledSlot(parsedDate) {
                    resolvedDateLabel = "\(Self.formatScheduledSlot(parsedDate)) · \(cleanSlot)"
                } else if let parsedDate {
                    resolvedDateLabel = Self.formatScheduledSlot(parsedDate)
                } else if !cleanSlot.isEmpty {
                    resolvedDateLabel = cleanSlot
                } else {
                    resolvedDateLabel = cleanNotes.isEmpty ? "Scheduled" : cleanNotes
                }
                return SessionBooking(
                    id: UUID(uuidString: b.id) ?? Self.deterministicUUID(seed: "session:\(b.id)"),
                    remoteId: b.id,
                    mentorId: b.mentor_id,
                    peerName: peerName,
                    type: Self.formatTierWithPrice(tier: b.tier, priceEur: b.price_eur),
                    dateLabel: resolvedDateLabel,
                    scheduledAt: parsedDate,
                    topic: isStructuredRow ? cleanNotes : "",
                    priceEur: b.price_eur,
                    status: b.status.capitalized
                )
            }
        setIfChanged(\.sessions, nextSessions)

        let nextMentorRequests = remoteBookings
            .filter { $0.mentor_id == uid }
            .map { b in
                let student = profileMap[b.student_id]
                let sName = (student?.full_name.isEmpty == false ? student?.full_name : nil) ?? student?.email ?? "Student"
                let sOrigin = (student?.home_country?.isEmpty == false ? student?.home_country : nil) ?? "Origin not set"
                let sUni = (student?.target_university?.isEmpty == false ? student?.target_university : nil) ?? "Undecided"
                let parsedDate = Self.parseISO8601(b.scheduled_at)
                let cleanSlot = b.slot_label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let cleanNotes = b.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let isStructuredRow = !cleanSlot.isEmpty || parsedDate != nil
                let resolvedSlot: String
                if let parsedDate, !cleanSlot.isEmpty, cleanSlot != Self.formatScheduledSlot(parsedDate) {
                    resolvedSlot = "\(Self.formatScheduledSlot(parsedDate)) · \(cleanSlot)"
                } else if let parsedDate {
                    resolvedSlot = Self.formatScheduledSlot(parsedDate)
                } else {
                    resolvedSlot = cleanSlot
                }
                let resolvedTopic = isStructuredRow
                    ? (cleanNotes.isEmpty ? "No topic note provided" : cleanNotes)
                    : (cleanNotes.isEmpty ? "Session request" : cleanNotes)
                return MentorRequest(
                    id: UUID(uuidString: b.id) ?? Self.deterministicUUID(seed: "req:\(b.id)"),
                    remoteId: b.id,
                    studentId: b.student_id,
                    studentName: sName,
                    route: "\(sOrigin) → \(sUni)",
                    tier: Self.formatTierWithPrice(tier: b.tier, priceEur: b.price_eur),
                    topic: resolvedTopic,
                    slotLabel: resolvedSlot,
                    scheduledAt: parsedDate,
                    priceEur: b.price_eur,
                    status: b.status == "confirmed" ? "accepted" : b.status
                )
            }
        setIfChanged(\.mentorRequests, nextMentorRequests)

        let nextAssignedTasks = remoteMentorTasks.map { t in
            let student = profileMap[t.user_id]
            let sName = (student?.full_name.isEmpty == false ? student?.full_name : nil) ?? student?.email ?? "Mentee"
            return KitTask(
                id: UUID(uuidString: t.id) ?? Self.deterministicUUID(seed: "mentor_kit:\(t.id)"),
                phase: KitPhase(rawValue: t.phase) ?? .preArrival,
                title: t.title,
                subtitle: t.subtitle ?? "",
                updatedByMentor: "Assigned to \(sName)",
                mentorNote: t.mentor_note ?? "",
                isDone: t.is_done,
                recipientEmail: sName,
                mentorId: t.mentor_id,
                isCustom: true
            )
        }
        setIfChanged(\.mentorAssignedTasks, nextAssignedTasks)
        if let groups = try? await SupabaseService.shared.fetchPeerGroups() {
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            setIfChanged(\.peerGroups, groups)
        }
        if let memberships = try? await SupabaseService.shared.fetchMyGroupMemberships() {
            guard isSignedIn, loadGeneration == gen, SupabaseService.shared.currentUserId == sessionUid else { return }
            setIfChanged(\.myGroupMemberships, memberships)
        }
    }

    private static func scrubLegacyPrivilegeDefaults() {
        for key in ["btdt_is_admin", "btdt_user_role", "btdt_account_status", "btdt_mentor_verified", "btdt_mentor_edu", "btdt_sb_role", "btdt_registered_emails"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func signOut(clearingUserId: String? = nil) {
        let uidToClear = clearingUserId ?? SupabaseService.shared.currentUserId
        loadGeneration += 1
        pendingReloadAfterCurrent = false
        isSignedIn = false
        isAdmin = false
        isProfileLoaded = false
        profileLoadFailed = false
        Self.scrubLegacyPrivilegeDefaults()
        isInChatThread = false
        safeProtocolAccepted = false
        userName = ""
        userEmail = ""
        userRole = ""
        accountStatus = "pending"
        avatarUrl = nil
        studentIdUrl = nil
        studentOnboarded = false
        mentorOnboarded = false
        mentorVerified = false
        studentBio = ""
        studentStage = "Applying"
        homeCountry = "India"
        targetCountry = "Germany"
        targetUniversity = "TU Munich"
        universityUndecided = false
        mentorHomeCountry = "India"
        mentorHostCountry = "Germany"
        mentorUniversity = "TU Munich"
        mentorBio = ""
        mentorDegree = ""
        mentorEduEmail = ""
        mentorLanguagesRaw = "English"
        mentorAura = 0
        acceptAsync = true
        acceptCalls = true
        acceptPickup = true
        isMentorOnline = true
        calendarConnected = false
        availableDaysRaw = "Mon,Tue,Wed,Thu,Fri"
        startTimeTs = (Calendar.current.date(from: DateComponents(hour: 10, minute: 30)) ?? Date()).timeIntervalSince1970
        endTimeTs = (Calendar.current.date(from: DateComponents(hour: 18, minute: 0)) ?? Date()).timeIntervalSince1970
        lastOnlineTimestamp = 0
        selectedTab = 0
        mentorTab = 0
        peers = []
        threads = []
        mentorThreads = []
        sessions = []
        mentorRequests = []
        mentorAssignedTasks = []
        peerGroups = []
        myGroupMemberships = []
        mentorPhotoData = nil
        studentPhotoData = nil
        try? FileManager.default.removeItem(at: photoFileURL)
        try? FileManager.default.removeItem(at: studentPhotoFileURL)
        if let uid = uidToClear, !uid.isEmpty {
            UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks_\(uid)")
        }
        if let currentUid = SupabaseService.shared.currentUserId, !currentUid.isEmpty {
            UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks_\(currentUid)")
        }
        UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks_local")
        UserDefaults.standard.removeObject(forKey: "btdt_custom_kit_tasks")
        UserDefaults.standard.removeObject(forKey: "btdt_thread_seen_counts")
        kitTasks = Self.defaultKitTasks(from: "India", to: "Germany", userId: "local")
        SupabaseService.shared.signOut()
    }

    @Published var peerGroups: [RemotePeerGroup] = []
    @Published var myGroupMemberships: [RemoteGroupMembership] = []

    @Published var peers: [Peer] = []

    @Published var threads: [ChatThread] = []
    @Published var mentorThreads: [ChatThread] = []

    @Published var kitTasks: [KitTask] = []
    @Published var mentorAssignedTasks: [KitTask] = []

    @Published var sessions: [SessionBooking] = []

    init() {
        Self.scrubLegacyPrivilegeDefaults()
        mentorPhotoData = try? Data(contentsOf: photoFileURL)
        studentPhotoData = try? Data(contentsOf: studentPhotoFileURL)
        let uid = SupabaseService.shared.currentUserId ?? "local"
        let origin = UserDefaults.standard.string(forKey: "btdt_student_home") ?? "India"
        let destination = UserDefaults.standard.string(forKey: "btdt_student_target_country") ?? "Germany"
        let custom = Self.loadCustomKitTasks(for: uid)
        kitTasks = Self.mergeKitTasks(existing: custom, origin: origin, destination: destination, userId: uid)
        NotificationCenter.default.publisher(for: SupabaseService.sessionInvalidatedNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                let expiredUid = note.userInfo?["uid"] as? String
                self?.signOut(clearingUserId: expiredUid)
            }
            .store(in: &cancellables)
        if isSignedIn {
            Task { await loadFromSupabase() }
        }
    }

    var completedKitCount: Int { kitTasks.filter(\.isDone).count }

    func saveCustomKitTasks(_ tasks: [KitTask], for uid: String? = nil) {
        // Never cache mentor-assigned tasks locally; the server owns them.
        let customs = tasks.filter { $0.isCustom && $0.mentorId == nil }
        let key = "btdt_custom_kit_tasks_\(uid ?? SupabaseService.shared.currentUserId ?? "local")"
        if let data = try? JSONEncoder().encode(customs) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func addStudentCustomTask(phase: KitPhase, title: String) async throws {
        // Client-side UX cap only; Postgres kit_tasks constraints are the server authority.
        try SupabaseService.validateMaxLength(title, max: SupabaseService.ClientInputLimits.kitTaskTitle, fieldName: "Task title")
        let uid = SupabaseService.shared.currentUserId
        let newTask = KitTask(
            phase: phase,
            title: title,
            subtitle: "Custom checklist item",
            updatedByMentor: "Added by you · Just now",
            mentorNote: "Custom item added by you.",
            isCustom: true
        )
        try await SupabaseService.shared.createKitTask(
            id: newTask.id.uuidString.lowercased(),
            phase: phase.rawValue,
            title: title,
            subtitle: newTask.subtitle,
            mentorNote: newTask.mentorNote
        )
        kitTasks.append(newTask)
        saveCustomKitTasks(kitTasks, for: uid)
    }

    func addMentorChecklistTask(phase: KitPhase, title: String, subtitle: String, note: String, recipientEmail: String = "") async throws {
        // Client-side UX caps only; Postgres kit_tasks constraints are the server authority.
        try SupabaseService.validateMaxLength(title, max: SupabaseService.ClientInputLimits.kitTaskTitle, fieldName: "Task title")
        try SupabaseService.validateMaxLength(note, max: SupabaseService.ClientInputLimits.kitTaskNote, fieldName: "Mentor note")
        let uid = SupabaseService.shared.currentUserId
        let targetUid = UUID(uuidString: recipientEmail) != nil ? recipientEmail : nil
        let task = KitTask(
            phase: phase,
            title: title,
            subtitle: subtitle,
            updatedByMentor: "Added by \(userName.isEmpty ? "Mentor" : userName) · Just now",
            mentorNote: note,
            isDone: false,
            recipientEmail: recipientEmail,
            mentorId: uid,
            isCustom: true
        )
        try await SupabaseService.shared.upsertKitTask(
            id: task.id.uuidString.lowercased(),
            phase: phase.rawValue,
            title: title,
            subtitle: subtitle,
            mentorNote: note,
            isDone: false,
            targetUserId: targetUid,
            mentorId: uid
        )
        // Only cache into local UserDefaults/store when the task belongs to the logged-in user
        if targetUid == nil || targetUid == uid {
            kitTasks.insert(task, at: 0)
            saveCustomKitTasks(kitTasks, for: uid)
        }
        if let targetUid, targetUid != uid {
            let menteeName = mentorThreads.first(where: { $0.peer.remoteId == targetUid })?.peer.name
                ?? mentorRequests.first(where: { $0.studentId == targetUid })?.studentName
                ?? "Mentee"
            var assigned = task
            assigned.recipientEmail = menteeName
            assigned.updatedByMentor = "Assigned to \(menteeName)"
            mentorAssignedTasks.insert(assigned, at: 0)
        }
    }

    static func loadCustomKitTasks(for uid: String? = nil) -> [KitTask] {
        let scopedKey = "btdt_custom_kit_tasks_\(uid ?? "local")"
        let data = UserDefaults.standard.data(forKey: scopedKey) ?? UserDefaults.standard.data(forKey: "btdt_custom_kit_tasks")
        guard let data, let decoded = try? JSONDecoder().decode([KitTask].self, from: data) else {
            return []
        }
        return decoded.filter { $0.mentorId == nil }
    }

    /// Stable ids of default tasks for every destination, so stale defaults from a previous country aren't treated as custom.
    static func allDefaultKitTaskIds(userId: String) -> Set<UUID> {
        let destinations = ["Germany", "Poland", "United Kingdom", "United States", "Netherlands", "Switzerland", "Canada", "Australia", "Other"]
        return Set(destinations.flatMap { defaultKitTasks(from: "", to: $0, userId: userId).map(\.id) })
    }

    static func mergeKitTasks(existing: [KitTask], origin: String, destination: String, userId: String = "local") -> [KitTask] {
        let defaults = defaultKitTasks(from: origin, to: destination, userId: userId)
        let defaultIds = Set(defaults.map(\.id))
        let staleDefaultIds = allDefaultKitTaskIds(userId: userId).subtracting(defaultIds)
        var byId: [UUID: KitTask] = [:]
        var extraTasks: [KitTask] = []
        var seenExtraTitles: Set<String> = []

        for task in existing {
            let key = task.title.lowercased()
            if staleDefaultIds.contains(task.id) { continue }
            let matchId = defaultIds.contains(task.id) ? task.id : defaults.first(where: { $0.title.lowercased() == key })?.id
            if let matchId {
                if byId[matchId] == nil {
                    byId[matchId] = task
                }
            } else if !seenExtraTitles.contains(key) {
                seenExtraTitles.insert(key)
                extraTasks.append(task)
            }
        }

        let mergedDefaults = defaults.map { byId[$0.id] ?? $0 }
        return extraTasks + mergedDefaults
    }

    static func defaultKitTasks(from origin: String, to destination: String, userId: String = "local") -> [KitTask] {
        let localBank: String
        let registration: String
        let insurance: String
        switch destination {
        case "Germany":
            localBank = "Blocked Account (Sperrkonto) & Girokonto"
            registration = "Anmeldung City Address Registration"
            insurance = "TK / AOK Public Student Health Insurance"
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
        case "Switzerland":
            localBank = "UBS / ZKB Student Bank Account"
            registration = "Canton Residence Permit (Ausländerausweis)"
            insurance = "Swisscare / KVG Insurance Exemption"
        case "Canada":
            localBank = "RBC / TD / Scotiabank Student Account"
            registration = "Study Permit & SIN Registration"
            insurance = "UHIP / Provincial Health Coverage"
        case "Australia":
            localBank = "Commonwealth / ANZ Student Account"
            registration = "Tax File Number (TFN) & Campus Check-In"
            insurance = "OSHC Overseas Student Health Cover"
        default:
            localBank = "Local Student Bank Account"
            registration = "City Hall / Residence Registration"
            insurance = "Public Student Health Insurance"
        }

        func stable(_ key: String) -> UUID {
            deterministicUUID(seed: "btdt-default:\(userId):\(destination):\(key)")
        }

        return [
            KitTask(id: stable("docs"), phase: .preArrival, title: "Documents to Bring from \(origin)", subtitle: "Passport, offer letter, apostilled transcripts & visa docs", updatedByMentor: "Default checklist item", mentorNote: "Check exact originals & certified copies required for \(destination).", isDone: false),
            KitTask(id: stable("essentials"), phase: .essentials, title: "Essentials & Packing Shopping List", subtitle: "Universal adapter, weather-ready coat, basic meds, unlocked phone", updatedByMentor: "Default checklist item", mentorNote: "Pack for \(destination) weather, power plugs, and first-week essentials.", isDone: false),
            KitTask(id: stable("sim"), phase: .dayOne, title: "eSIM & Local SIM Network", subtitle: "Best local carrier & student data plan in \(destination)", updatedByMentor: "Default checklist item", mentorNote: "Compare local student SIM & eSIM data plans for \(destination).", isDone: false),
            KitTask(id: stable("transit"), phase: .dayOne, title: "Airport to Campus Transit", subtitle: "Best train/bus pass from airport to campus", updatedByMentor: "Default checklist item", mentorNote: "Look up airport-to-campus routes & student transit passes in \(destination).", isDone: false),
            KitTask(id: stable("insurance"), phase: .postArrival, title: insurance, subtitle: "Mandatory student coverage in \(destination)", updatedByMentor: "Default checklist item", mentorNote: "Review mandatory student health insurance enrollment for \(destination).", isDone: false),
            KitTask(id: stable("registration"), phase: .postArrival, title: registration, subtitle: "Local address & student permit setup", updatedByMentor: "Default checklist item", mentorNote: "Required within your first 14 days in \(destination).", isDone: false),
            KitTask(id: stable("bank"), phase: .postArrival, title: localBank, subtitle: "Opening your local student bank account", updatedByMentor: "Default checklist item", mentorNote: "Compare low- or zero-fee student bank accounts in \(destination).", isDone: false)
        ]
    }
}
