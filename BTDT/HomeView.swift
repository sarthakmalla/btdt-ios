import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var showProfileSheet = false

    private var destinationLabel: String {
        store.universityUndecided ? store.targetCountry : store.targetUniversity
    }

    private var nextMilestoneTitle: String {
        switch store.studentStage {
        case "Offer Letter Received": return "Lock in housing, health cover & visa slot"
        case "Applying":
            return store.targetCountry == "Germany"
                ? "Finalize VPD, Uni-Assist & statement of purpose"
                : "Finalize transcripts, test scores & statement of purpose"
        default: return "Shortlist 3 target universities & compare living costs"
        }
    }

    private var nextMilestoneSubtitle: String {
        switch store.studentStage {
        case "Offer Letter Received": return "Talk to a senior on campus before paying any deposit."
        case "Applying": return "Get your documents reviewed by someone admitted to your course."
        default: return "Ask mentors about part-time jobs, language & campus life."
        }
    }

    private var quickFacts: (living: String, intake: String, housing: String, currencyIcon: String) {
        switch store.targetCountry {
        case "United States": return ("$1,600/mo", "Aug / Jan", "12w prior", "dollarsign.circle.fill")
        case "United Kingdom": return ("£1,200/mo", "Sep / Jan", "10w prior", "sterlingsign.circle.fill")
        case "Canada": return ("C$1,500/mo", "Sep / Jan", "10w prior", "dollarsign.circle.fill")
        case "Australia": return ("A$1,700/mo", "Feb / Jul", "8w prior", "dollarsign.circle.fill")
        case "Poland": return ("2,800 PLN/mo", "Oct / Feb", "6w prior", "banknote.fill")
        case "Switzerland": return ("CHF 1,850/mo", "Sep / Feb", "10w prior", "francsign.circle.fill")
        case "Netherlands": return ("€1,150/mo", "Sep / Feb", "12w prior", "eurosign.circle.fill")
        case "Italy": return ("€850/mo", "Sep / Feb", "8w prior", "eurosign.circle.fill")
        case "Ireland": return ("€1,350/mo", "Sep / Jan", "10w prior", "eurosign.circle.fill")
        case "Belgium": return ("€1,000/mo", "Sep / Feb", "8w prior", "eurosign.circle.fill")
        default: return ("€950/mo", "Oct / Apr", "8w prior", "eurosign.circle.fill")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 13) {
                    // Compact Branded Top Bar with Profile Photo, Name & Route
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            BTDTLogoMark(size: 20)
                            Text("BTDT")
                                .font(.title3.bold())
                        }
                        Spacer()
                        Button {
                            showProfileSheet = true
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(store.userName.isEmpty ? "Student" : store.userName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(store.homeCountry) → \(destinationLabel)")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(Color.crimzon)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                                if let data = store.studentPhotoData, let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 34, height: 34)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(Color.crimzon.opacity(0.5), lineWidth: 1))
                                } else if let urlStr = store.avatarUrl, let url = URL(string: urlStr) {
                                    AsyncImage(url: url) { phase in
                                        if let img = phase.image {
                                            img.resizable().scaledToFill()
                                        } else {
                                            Circle().fill(Color.crimzon.opacity(0.22))
                                        }
                                    }
                                    .frame(width: 34, height: 34)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.crimzon.opacity(0.5), lineWidth: 1))
                                } else {
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.22))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String((store.userName.isEmpty ? "S" : store.userName).prefix(1)).uppercased())
                                                .font(.caption.bold())
                                                .foregroundStyle(Color.crimzon)
                                        )
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                    .sheet(isPresented: $showProfileSheet) {
                        NavigationStack {
                            StudentOnboardingView(isEditingProfile: true)
                                .toolbar {
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("Done") { showProfileSheet = false }
                                            .foregroundStyle(Color.crimzon)
                                    }
                                }
                        }
                    }

                    // Route & Move Hero Card (inspired by reference)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(store.studentStage.uppercased())
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.crimzon.opacity(0.22))
                                .foregroundStyle(Color.crimzon)
                                .clipShape(Capsule())
                            Spacer()
                            HStack(spacing: 4) {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                                Text("\(store.peers.filter(\.isOnline).count) Mentors Online")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("FROM")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.white.opacity(0.5))
                                Text(store.homeCountry)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                            Image(systemName: "airplane")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.crimzon)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("DESTINATION")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.white.opacity(0.5))
                                Text(store.universityUndecided ? "Undecided" : store.targetUniversity)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(store.targetCountry)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .padding(12)
                        .background(Color.black.opacity(0.28))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if !store.studentBio.isEmpty {
                            Text(store.studentBio)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(2)
                        }

                        HStack(spacing: 10) {
                            Button { store.selectedTab = 2 } label: {
                                Label("Ask a Senior", systemImage: "bubble.left.and.bubble.right.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button { store.selectedTab = 4 } label: {
                                Label("My Sessions (\(store.sessions.count))", systemImage: "calendar")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.08))
                                    .foregroundStyle(.white)
                                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                    .background(
                        LinearGradient(
                            colors: [Color.crimzon.opacity(0.24), Color.crimzonDeep.opacity(0.48), Color.cardSurface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.crimzon.opacity(0.32), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                    // 1. Stage-Aware Next Milestone
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("NEXT MILESTONE")
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(Color.crimzon)
                            Spacer()
                            Text(store.studentStage)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        Text(nextMilestoneTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(nextMilestoneSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            store.selectedTab = 1
                        } label: {
                            Text("Browse Verified Mentors →")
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
                            Text("Recent Mentor Activity")
                                .font(.headline)
                            Spacer()
                            Button("Open Chat") { store.selectedTab = 2 }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        if store.threads.isEmpty {
                            Text("No active conversations yet. Message a mentor in the Mentors tab.")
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
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.2))
                                        .frame(width: 38, height: 38)
                                        .overlay(Text(String(thread.peer.name.prefix(1))).bold().foregroundStyle(Color.crimzon))
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(thread.peer.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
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
                        Text("\(store.targetCountry) Quick Facts")
                            .font(.headline)
                        HStack(spacing: 10) {
                            QuickFactCard(label: "LIVING", value: quickFacts.living, icon: quickFacts.currencyIcon)
                            QuickFactCard(label: "INTAKE", value: quickFacts.intake, icon: "calendar")
                            QuickFactCard(label: "HOUSING", value: quickFacts.housing, icon: "house.fill")
                        }
                    }

                    // Safe Student Protocol Banner
                    HStack(spacing: 12) {
                        Image(systemName: "shield.checkered")
                            .font(.title2)
                            .foregroundStyle(Color.crimzon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Protected Safe-Chat")
                                .font(.subheadline.weight(.semibold))
                            Text("Phone numbers, emails, and off-platform links are automatically blocked.")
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
                .padding(.bottom, 16)
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .background(AltiqBackground())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct QuickTile: View {
    let icon: String
    let title: String
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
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
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
