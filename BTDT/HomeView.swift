import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: BTDTStore

    private var destinationLabel: String {
        store.universityUndecided ? store.targetCountry : store.targetUniversity
    }

    private var localizedStage: String {
        switch store.studentStage {
        case "Offer Letter Received":
            return String(localized: "onboarding.stage.offer_letter_full", defaultValue: "Offer Letter Received")
        case "Applying":
            return String(localized: "onboarding.stage.applying", defaultValue: "Applying")
        case "Just Exploring":
            return String(localized: "onboarding.stage.exploring_full", defaultValue: "Just Exploring")
        default:
            return store.studentStage
        }
    }

    private var nextMilestoneTitle: String {
        switch store.studentStage {
        case "Offer Letter Received":
            return String(localized: "home.milestone.offer_title", defaultValue: "Lock in housing, health cover & visa slot")
        case "Applying":
            return store.targetCountry == "Germany"
                ? String(localized: "home.milestone.applying_de_title", defaultValue: "Finalize VPD, Uni-Assist & statement of purpose")
                : String(localized: "home.milestone.applying_title", defaultValue: "Finalize transcripts, test scores & statement of purpose")
        default:
            return String(localized: "home.milestone.exploring_title", defaultValue: "Shortlist 3 target universities & compare living costs")
        }
    }

    private var nextMilestoneSubtitle: String {
        switch store.studentStage {
        case "Offer Letter Received":
            return String(localized: "home.milestone.offer_subtitle", defaultValue: "Talk to a senior on campus before paying any deposit.")
        case "Applying":
            return String(localized: "home.milestone.applying_subtitle", defaultValue: "Get your documents reviewed by someone admitted to your course.")
        default:
            return String(localized: "home.milestone.exploring_subtitle", defaultValue: "Ask mentors about part-time jobs, language & campus life.")
        }
    }

    private func weeksPrior(_ weeks: Int) -> String {
        String(localized: "home.fact.weeks_prior", defaultValue: "\(weeks)w prior")
    }

    private var quickFacts: (living: String, intake: String, housing: String, currencyIcon: String) {
        switch store.targetCountry {
        case "United States": return ("$1,600/mo", "Aug / Jan", weeksPrior(12), "dollarsign.circle.fill")
        case "United Kingdom": return ("£1,200/mo", "Sep / Jan", weeksPrior(10), "sterlingsign.circle.fill")
        case "Canada": return ("C$1,500/mo", "Sep / Jan", weeksPrior(10), "dollarsign.circle.fill")
        case "Australia": return ("A$1,700/mo", "Feb / Jul", weeksPrior(8), "dollarsign.circle.fill")
        case "Poland": return ("2,800 PLN/mo", "Oct / Feb", weeksPrior(6), "banknote.fill")
        case "Switzerland": return ("CHF 1,850/mo", "Sep / Feb", weeksPrior(10), "francsign.circle.fill")
        case "Netherlands": return ("€1,150/mo", "Sep / Feb", weeksPrior(12), "eurosign.circle.fill")
        case "Italy": return ("€850/mo", "Sep / Feb", weeksPrior(8), "eurosign.circle.fill")
        case "Ireland": return ("€1,350/mo", "Sep / Jan", weeksPrior(10), "eurosign.circle.fill")
        case "Belgium": return ("€1,000/mo", "Sep / Feb", weeksPrior(8), "eurosign.circle.fill")
        default: return ("€950/mo", "Oct / Apr", weeksPrior(8), "eurosign.circle.fill")
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                    // Route & Move Hero Card (inspired by reference)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(localizedStage.uppercased())
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.crimzon.opacity(0.22))
                                .foregroundStyle(Color.crimzon)
                                .clipShape(Capsule())
                            Spacer()
                            HStack(spacing: 4) {
                                Circle().fill(Color.crimzon.opacity(0.8)).frame(width: 6, height: 6)
                                let onlineCount = store.peers.filter(\.isOnline).count
                                Text(String(localized: "home.mentors_online", defaultValue: "\(onlineCount) mentors accepting messages"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "onboarding.label.from", defaultValue: "FROM"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(store.homeCountry)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: "airplane")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.crimzon)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(String(localized: "home.label.destination", defaultValue: "DESTINATION"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(store.universityUndecided ? String(localized: "onboarding.action.undecided", defaultValue: "Undecided") : store.targetUniversity)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(store.targetCountry)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(Color.cardSurface.opacity(0.75))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if !store.studentBio.isEmpty {
                            Text(store.studentBio)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        HStack(spacing: 10) {
                            Button { store.selectedTab = 2 } label: {
                                Label(String(localized: "home.action.ask_senior", defaultValue: "Ask a Senior"), systemImage: "bubble.left.and.bubble.right.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button { store.selectedTab = 4 } label: {
                                let sessionCount = store.sessions.count
                                Label(String(localized: "home.action.my_sessions", defaultValue: "My Sessions (\(sessionCount))"), systemImage: "calendar")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.cardSurface)
                                    .foregroundStyle(.primary)
                                    .overlay(Capsule().stroke(Color.surfaceBorder, lineWidth: 0.9))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                    .background(
                        LinearGradient(
                            colors: [Color.crimzon.opacity(0.12), Color.crimzonDeep, Color.cardSurface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.crimzon.opacity(0.28), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                    // 1. Stage-Aware Next Milestone
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(String(localized: "home.milestone.badge", defaultValue: "NEXT MILESTONE"))
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(Color.crimzon)
                            Spacer()
                            Text(localizedStage)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(nextMilestoneTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(nextMilestoneSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            store.selectedTab = 1
                        } label: {
                            Text(String(localized: "home.action.browse_mentors", defaultValue: "Browse Mentors →"))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.crimzon.opacity(0.2))
                                .foregroundStyle(Color.crimzon)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // 2. Recent Mentor Activity
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(String(localized: "home.recent_activity.title", defaultValue: "Recent Mentor Activity"))
                                .font(.headline)
                            Spacer()
                            Button(String(localized: "home.recent_activity.open_chat", defaultValue: "Open Chat")) { store.selectedTab = 2 }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        if store.threads.isEmpty {
                            Text(String(localized: "home.recent_activity.empty", defaultValue: "No active conversations yet. Message a mentor in the Mentors tab."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            ForEach($store.threads.prefix(2)) { $thread in
                            NavigationLink(destination: ChatThreadView(thread: $thread)) {
                                HStack(spacing: 12) {
                                    PeerAvatarView(name: thread.peer.name, avatarUrl: thread.peer.avatarUrl, size: 38)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(thread.peer.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text(thread.messages.last?.timestamp ?? "")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(thread.lastPreviewText)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(12)
                                .background(Color.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            }
                        }
                    }

                    // 3. Campus Quick Facts
                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(localized: "home.quick_facts.title", defaultValue: "\(store.targetCountry) Quick Facts"))
                            .font(.headline)
                        HStack(spacing: 10) {
                            QuickFactCard(label: String(localized: "home.fact.living", defaultValue: "LIVING"), value: quickFacts.living, icon: quickFacts.currencyIcon)
                            QuickFactCard(label: String(localized: "home.fact.intake", defaultValue: "INTAKE"), value: quickFacts.intake, icon: "calendar")
                            QuickFactCard(label: String(localized: "home.fact.housing", defaultValue: "HOUSING"), value: quickFacts.housing, icon: "house.fill")
                        }
                    }

                    // Safe Student Protocol Banner
                    HStack(spacing: 12) {
                        Image(systemName: "shield.checkered")
                            .font(.title2)
                            .foregroundStyle(Color.crimzon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "home.safe_chat.title", defaultValue: "Protected Safe-Chat"))
                                .font(.subheadline.weight(.semibold))
                            Text(String(localized: "home.safe_chat.subtitle", defaultValue: "Phone numbers, emails, and off-platform links are automatically blocked."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .refreshable {
            await store.loadFromSupabase()
        }
    }
}

private struct QuickFactCard: View {
    let label: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(Color.crimzon)
            Text(value)
                .font(.subheadline.bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.surfaceBorder, lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
