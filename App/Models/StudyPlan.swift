import Foundation

/// План до цели: сколько ещё пройти до выбранного уровня к дате и успевает ли ученик.
/// «Шаг» — один проход урока (у каждого урока 3 уровня), «Повторение» раздела или история.
struct StudyPlan {
    let goal: String
    let date: Date
    let daysLeft: Int
    let stepsLeft: Int
    let perDay: Double
    let minutesPerDay: Int
    let pacePerDay: Double
    let projectedDate: Date?

    /// Минут на один шаг (урок ≈ 6 мин) и на ежедневное повторение и разговор.
    static let minutesPerStep = 6.0
    static let dailyExtraMinutes = 15

    var isDone: Bool { stepsLeft == 0 }
    var isOverdue: Bool { daysLeft <= 0 && !isDone }
    var onTrack: Bool { isDone || (daysLeft > 0 && pacePerDay >= perDay * 0.95) }

    static func make(store: ProgressStore, course: CourseStore) -> StudyPlan? {
        guard let date = store.state.goalDate else { return nil }
        var steps = 0
        for unit in course.units(upTo: store.state.goalLevel) {
            for lesson in unit.lessons {
                let level = store.lessonLevel(lesson.id)
                steps += lesson.isReview ? (level > 0 ? 0 : 1) : max(0, 3 - level)
            }
            if let story = unit.story, !store.state.completedStories.contains(story.id) {
                steps += 1
            }
        }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        let perDay = days > 0 ? Double(steps) / Double(days) : Double(steps)

        let recent = (0..<14).reduce(0) { sum, ago in
            sum + (store.state.activityByDay[ProgressStore.dayKey(daysAgo: ago)] ?? 0)
        }
        let pace = Double(recent) / 14
        var projected: Date?
        if pace > 0 {
            projected = calendar.date(byAdding: .day, value: Int((Double(steps) / pace).rounded(.up)), to: today)
        }
        let minutes = steps == 0 ? 0 : Int((perDay * minutesPerStep).rounded(.up)) + dailyExtraMinutes

        return StudyPlan(goal: store.state.goalLevel, date: date, daysLeft: days, stepsLeft: steps,
                         perDay: perDay, minutesPerDay: minutes, pacePerDay: pace, projectedDate: projected)
    }

    /// Дневная цель в XP, соответствующая плану (урок ≈ 12 XP).
    var suggestedDailyGoal: Int {
        let needed = Int((perDay * 12).rounded(.up))
        return [10, 20, 30, 50, 80, 120].first { $0 >= needed } ?? 120
    }
}
