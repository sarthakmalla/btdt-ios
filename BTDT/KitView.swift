import SwiftUI

struct KitView: View {
    @EnvironmentObject var store: BTDTStore

    private func zoneMeta(for phase: KitPhase) -> (icon: String, subtitle: String, color: Color) {
        switch phase {
        case .preArrival:
            return ("doc.text.magnifyingglass", String(localized: "kit.phase.pre_arrival_subtitle", defaultValue: "Documents, Proof of Funds & Visa Interview"), .crimzon)
        case .essentials:
            return ("bag.fill", String(localized: "kit.phase.essentials_subtitle", defaultValue: "Packing & Shopping List Before Departure"), .blue)
        case .dayOne:
            return ("airplane.arrival", String(localized: "kit.phase.day_one_subtitle", defaultValue: "eSIM, Local Carrier & Airport Transit"), .orange)
        case .postArrival:
            return ("building.columns.fill", String(localized: "kit.phase.post_arrival_subtitle", defaultValue: "Public Health Insurance, City Reg & Student ID"), .green)
        }
    }

    var body: some View {
        List {
            Section {
                    HStack(spacing: 10) {
                        Image(systemName: "person.badge.shield.checkmark.fill")
                            .foregroundStyle(Color.crimzon)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            let dest = store.universityUndecided ? store.targetCountry : store.targetUniversity
                            Text(String(localized: "kit.header.personalized", defaultValue: "Personalized for \(store.homeCountry) → \(dest)"))
                                .font(.subheadline.weight(.semibold))
                            Text(String(localized: "kit.header.subtitle", defaultValue: "Tasks & notes are kept up to date by your matched mentors."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(store.completedKitCount)/\(store.kitTasks.count)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(Color.crimzon)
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
                                Text(phase.localizedTitle)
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
                                .background(Color.black.opacity(0.06))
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
    }
}

struct KitZoneDetailView: View {
    @EnvironmentObject var store: BTDTStore
    let phase: KitPhase
    @State private var newTaskTitle = ""
    @State private var syncError: String? = nil
    @State private var isAdding = false

    private var phaseTasks: [KitTask] {
        store.kitTasks.filter { $0.phase == phase }
    }

    private func toggleTask(_ task: KitTask) {
        guard let idx = store.kitTasks.firstIndex(where: { $0.id == task.id }) else { return }
        store.kitTasks[idx].isDone.toggle()
        let snapshot = store.kitTasks[idx]
        store.saveCustomKitTasks(store.kitTasks, for: SupabaseService.shared.currentUserId)
        syncError = nil
        Task {
            do {
                try await SupabaseService.shared.upsertKitTask(
                    id: snapshot.id.uuidString.lowercased(),
                    phase: snapshot.phase.rawValue,
                    title: snapshot.title,
                    subtitle: snapshot.subtitle,
                    mentorNote: snapshot.mentorNote,
                    isDone: snapshot.isDone,
                    mentorId: snapshot.mentorId
                )
            } catch {
                if let rIdx = store.kitTasks.firstIndex(where: { $0.id == snapshot.id }) {
                    store.kitTasks[rIdx].isDone.toggle()
                    store.saveCustomKitTasks(store.kitTasks, for: SupabaseService.shared.currentUserId)
                }
                syncError = String(localized: "kit.error.save_task", defaultValue: "Could not save task: \(error.localizedDescription)")
            }
        }
    }

    private func deleteTask(_ task: KitTask) {
        let removed = task
        store.kitTasks.removeAll { $0.id == task.id }
        store.saveCustomKitTasks(store.kitTasks, for: SupabaseService.shared.currentUserId)
        Task {
            do {
                try await SupabaseService.shared.deleteKitTask(id: removed.id.uuidString.lowercased())
            } catch {
                store.kitTasks.append(removed)
                store.saveCustomKitTasks(store.kitTasks, for: SupabaseService.shared.currentUserId)
                syncError = String(localized: "kit.error.delete_task", defaultValue: "Could not delete task: \(error.localizedDescription)")
            }
        }
    }

    var body: some View {
        List {
            if let syncError {
                Section {
                    Text(syncError)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }

            Section(phase.localizedTitle) {
                if phaseTasks.isEmpty {
                    Text(String(localized: "kit.zone.empty", defaultValue: "No tasks in this phase yet — add one below."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(phaseTasks) { task in
                    Button {
                        toggleTask(task)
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
                                if !task.mentorNote.isEmpty {
                                    Text(task.mentorNote)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                let isDefaultItem = task.updatedByMentor == "Default checklist item"
                                Text(isDefaultItem ? String(localized: "kit.default_item", defaultValue: "Default checklist item") : task.updatedByMentor)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(isDefaultItem ? Color.secondary : Color.crimzon)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions(edge: .trailing) {
                        if task.isCustom {
                            Button(String(localized: "common.delete", defaultValue: "Delete"), role: .destructive) {
                                deleteTask(task)
                            }
                        }
                    }
                }
            }

            Section(String(localized: "kit.section.add_custom", defaultValue: "Add Custom Task")) {
                HStack {
                    TextField(String(localized: "kit.field.task_placeholder", defaultValue: "e.g. Bring notarized birth certificate"), text: $newTaskTitle)
                    Button(String(localized: "common.add", defaultValue: "Add")) {
                        let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, !isAdding else { return }
                        isAdding = true
                        syncError = nil
                        newTaskTitle = ""
                        Task {
                            defer { isAdding = false }
                            do {
                                try await store.addStudentCustomTask(phase: phase, title: trimmed)
                            } catch {
                                syncError = String(localized: "kit.error.sync_new_task", defaultValue: "Could not sync new task: \(error.localizedDescription)")
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isAdding || newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(AltiqBackground())
        .navigationTitle(phase.localizedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.isInChatThread = true }
        .onDisappear { store.isInChatThread = false }
    }
}
