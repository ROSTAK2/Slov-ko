import SwiftUI

/// Карточка цели вверху карты: «B2 к 1 июня · 4 урока в день · успеваете».
struct PlanCard: View {
    @EnvironmentObject var store: ProgressStore
    @EnvironmentObject var course: CourseStore
    @State private var showPlan = false

    var body: some View {
        Button {
            Haptics.tap()
            showPlan = true
        } label: {
            HStack(spacing: 12) {
                Text("🎯").font(.title)
                VStack(alignment: .leading, spacing: 3) {
                    if let plan = StudyPlan.make(store: store, course: course) {
                        Text(verbatim: "\(plan.goal) к \(PlanFormat.date(plan.date))")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text(PlanFormat.summary(plan))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        Text("Поставьте цель")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text("Уровень и дата переезда — посчитаю норму на день")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if let plan = StudyPlan.make(store: store, course: course) {
                    PlanStatusPill(plan: plan)
                } else {
                    Image(systemName: "chevron.right").foregroundColor(.secondary)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color(.systemGray4), lineWidth: 1.5))
        }
        .buttonStyle(PressScale(scale: 0.98))
        .sheet(isPresented: $showPlan) {
            PlanSheet()
                .environmentObject(store)
                .environmentObject(course)
        }
    }
}

struct PlanStatusPill: View {
    let plan: StudyPlan

    var body: some View {
        let (text, color): (String, Color) = {
            if plan.isDone { return ("Готово ✓", Theme.green) }
            if plan.isOverdue { return ("Срок прошёл", Theme.red) }
            return plan.onTrack ? ("Успеваете", Theme.green) : ("Отстаёте", Theme.orange)
        }()
        return Text(text)
            .font(.caption.weight(.heavy))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color))
    }
}

enum PlanFormat {
    static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }

    static func number(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",") : "\(Int(value.rounded()))"
    }

    static func summary(_ plan: StudyPlan) -> String {
        if plan.isDone { return "Всё до \(plan.goal) пройдено — дальше разговор и чтение" }
        if plan.isOverdue { return "Осталось \(plan.stepsLeft) уроков — выберите новую дату" }
        return "\(number(plan.perDay)) урока в день · ~\(plan.minutesPerDay) мин"
    }
}

/// Настройка цели и подробный расчёт.
struct PlanSheet: View {
    @EnvironmentObject var store: ProgressStore
    @EnvironmentObject var course: CourseStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Цель", selection: $store.state.goalLevel) {
                        ForEach(CourseStore.levelOrder, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    DatePicker("Дата переезда или экзамена", selection: dateBinding,
                               in: Date()..., displayedComponents: .date)
                } header: {
                    Text("Моя цель")
                } footer: {
                    Text("B1 — свободно справляться в быту и на простой работе. B2 — работа и учёба на словацком, уровень многих работодателей и вузов.")
                }

                if let plan = StudyPlan.make(store: store, course: course) {
                    Section("Расчёт") {
                        row("Осталось шагов", "\(plan.stepsLeft)")
                        row("Дней до цели", "\(max(0, plan.daysLeft))")
                        row("Нужно в день", "\(PlanFormat.number(plan.perDay)) урока · ~\(plan.minutesPerDay) мин")
                        row("Ваш темп (14 дней)", "\(PlanFormat.number(plan.pacePerDay)) в день")
                        if let projected = plan.projectedDate {
                            row("В этом темпе успеете к", PlanFormat.date(projected))
                        } else {
                            row("В этом темпе успеете к", "—")
                        }
                        HStack {
                            Text("Статус")
                            Spacer()
                            PlanStatusPill(plan: plan)
                        }
                        if !plan.isDone {
                            Button("Поставить дневную цель по плану (\(plan.suggestedDailyGoal) XP)") {
                                store.state.dailyGoal = plan.suggestedDailyGoal
                                Haptics.success()
                            }
                        }
                    }
                    Section {
                        Text("Шаг — это один проход урока (у каждого урока 3 уровня), «Повторение» раздела или история. Урок ≈ 6 минут, плюс ~15 минут в день на карточки и разговор.")
                        Text("Только уроков для B2 мало: каждый день добавляйте 10–15 минут разговора с репетитором и слушайте словацкую речь — новости, подкасты, сериалы с субтитрами. Курс в приложении постепенно расширяется — план пересчитается сам.")
                    } header: {
                        Text("Как считается")
                    }
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    Section {
                        Button("Убрать цель", role: .destructive) {
                            store.state.goalDate = nil
                        }
                    }
                }
            }
            .navigationTitle("План до цели")
            .onAppear {
                // Открыли план — сразу показываем расчёт для цели «через полгода», дату можно поменять.
                if store.state.goalDate == nil {
                    store.state.goalDate = Calendar.current.date(byAdding: .month, value: 6, to: Date())
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .roundedDesign()
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: { store.state.goalDate ?? Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date() },
            set: { store.state.goalDate = $0 }
        )
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
