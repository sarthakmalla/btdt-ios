import SwiftUI

struct KitView: View {
    @EnvironmentObject var store: BTDTStore

    private func zoneMeta(for phase: KitPhase) -> (icon: String, subtitle: String, color: Color) {
        switch phase {
        case .preArrival:
            return ("doc.text.magnifyingglass", "Documents, Proof of Funds & Visa Interview", .crimzon)
        case .essentials:
            return ("bag.fill", "Packing & Shopping List Before Departure", .blue)
        case .dayOne:
            return ("airplane.arrival", "eSIM, Airport Transit & Student Bank Account", .orange)
        case .postArrival:
            return ("building.columns.fill", "Public Health Insurance, City Reg & Student ID", .green)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "person.badge.shield.checkmark.fill")
                            .foregroundStyle(Color.crimzon)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Personalized for \(store.homeCountry) → \(store.targetUniversity)")
                                .font(.subheadline.weight(.semibold))
                            Text("Tasks & notes are kept up to date by your matched mentors.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                ForEach(KitPhase.allCases, id: \.self) { phase in
                    let meta = zoneMeta(for: phase)
                    let tasks = store.kitTasks.filter { $0.phase == phase }
                    let doneCount = tasks.filter(\.isDone).count

                    NavigationLink(destination: KitZoneDetailView(phase: phase)) {
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(meta.color.opacity(0.18))
                                .frame(width: 46, height: 46)
                                .overlay(Image(systemName: meta.icon).font(.title3).foregroundStyle(meta.color))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(phase.rawValue)
                                    .font(.headline)
                                Text(meta.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Text("\(doneCount)/\(tasks.count)")
                                .font(.caption.monospacedDigit().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Capsule())
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .refreshable {
                await store.loadFromSupabase()
            }
            .scrollContentBackground(.hidden)
            .background(AltiqBackground())
            .navigationTitle("Relocation Kit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.selectedTab = 0 } label: { BTDTLogoMark(size: 18) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(store.completedKitCount)/\(store.kitTasks.count) Done")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.crimzon)
                }
            }
        }
    }
}

struct KitZoneDetailView: View {
    @EnvironmentObject var store: BTDTStore
    let phase: KitPhase
    @State private var newTaskTitle = ""

    var body: some View {
        List {
            Section(phase.rawValue) {
                if store.kitTasks.filter({ $0.phase == phase }).isEmpty {
                    Text("No tasks in this phase yet — add one below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach($store.kitTasks.filter { $0.wrappedValue.phase == phase }) { $task in
                    Button {
                        task.isDone.toggle()
                        let snapshot = task
                        Task {
                            try? await SupabaseService.shared.upsertKitTask(
                                id: snapshot.id.uuidString.lowercased(),
                                phase: snapshot.phase.rawValue,
                                title: snapshot.title,
                                subtitle: snapshot.subtitle,
                                mentorNote: snapshot.mentorNote,
                                isDone: snapshot.isDone
                            )
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(task.isDone ? .green : .secondary)
                                .font(.title3)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .strikethrough(task.isDone, color: .secondary)
                                Text(task.mentorNote)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.78))
                                Text(task.updatedByMentor)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.crimzon)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("Add Custom / Mentor Task") {
                HStack {
                    TextField("e.g. Bring notarized birth certificate", text: $newTaskTitle)
                    Button("Add") {
                        let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let newTask = KitTask(
                            phase: phase,
                            title: trimmed,
                            subtitle: "Custom checklist item",
                            updatedByMentor: "Added by you · Just now",
                            mentorNote: "Shared with your matched mentor for review."
                        )
                        store.kitTasks.append(newTask)
                        Task {
                            try? await SupabaseService.shared.createKitTask(
                                id: newTask.id.uuidString.lowercased(),
                                phase: phase.rawValue,
                                title: trimmed,
                                subtitle: newTask.subtitle,
                                mentorNote: newTask.mentorNote
                            )
                        }
                        newTaskTitle = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AltiqBackground())
        .navigationTitle(phase.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}
