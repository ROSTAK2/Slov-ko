import Foundation

struct WordPair: Codable, Hashable {
    var sk: String
    var ru: String
    /// «Ложный друг»: значение, которое русскоговорящий ошибочно ожидает (čerstvý ≠ черствый).
    var trap: String? = nil
}

/// Слово предложения с подсказкой: t — как написано, h — перевод части, g — номер части (-1 — сама по себе).
struct HintWord: Codable, Hashable {
    var t: String
    var h: String
    var g: Int
}

struct SentencePair: Codable, Hashable {
    var sk: String
    var ru: String
    var skw: [HintWord]? = nil
    var ruw: [HintWord]? = nil
}

/// Предложение с пропуском: `text` содержит «___», `options` — только неверные варианты.
struct FillItem: Codable, Hashable {
    var text: String
    var answer: String
    var options: [String]
    var ru: String
    var tip: String? = nil
    var w: [HintWord]? = nil
}

struct Lesson: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var words: [WordPair]
    var sentences: [SentencePair]
    var fills: [FillItem]
    var review: Bool? = nil

    var isReview: Bool { review == true }
}

/// Шаг истории: реплика (speaker + sk + ru) или вопрос на понимание.
struct StoryStep: Codable, Hashable {
    var speaker: String? = nil
    var sk: String? = nil
    var ru: String? = nil
    var question: String? = nil
    var answer: String? = nil
    var options: [String]? = nil

    var isQuestion: Bool { question != nil }
}

/// Короткая история-диалог к разделу: чтение + аудирование + вопросы.
struct Story: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var titleRu: String
    var steps: [StoryStep]
}

struct CourseUnit: Codable, Identifiable {
    var id: Int
    var level: String
    var title: String
    var subtitle: String
    var tip: String
    var lessons: [Lesson]
    /// Значок раздела и картинка-украшение для карты (эмодзи).
    var icon: String? = nil
    var art: String? = nil
    /// Номер на карте (по порядку); id не меняется, на нём держится прогресс.
    var number: Int? = nil
    var story: Story? = nil

    var displayNumber: Int { number ?? id }
}

struct Course: Codable {
    var units: [CourseUnit]
    var dictSk: [String: String]?
    var dictRu: [String: String]?
}

/// Словарь форм — подсказки для предложений без готового разбора (уроки от ИИ).
enum HintDictionary {
    static var sk: [String: String] = [:]
    static var ru: [String: String] = [:]

    static func words(_ text: String, slovak: Bool) -> [HintWord] {
        let dict = slovak ? sk : ru
        return text.split(separator: " ").map { raw in
            let word = String(raw)
            let key = word.trimmingCharacters(in: ExerciseFactory.trimSet).lowercased()
            return HintWord(t: word, h: key.contains("___") ? "" : (dict[key] ?? ""), g: -1)
        }
    }
}

final class CourseStore: ObservableObject {
    let units: [CourseUnit]
    let allLessons: [Lesson]
    let allWords: [WordPair]

    init() {
        if let url = Bundle.main.url(forResource: "course", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let course = try? JSONDecoder().decode(Course.self, from: data) {
            units = course.units
            HintDictionary.sk = course.dictSk ?? [:]
            HintDictionary.ru = course.dictRu ?? [:]
        } else {
            units = []
        }
        allLessons = units.flatMap { $0.lessons }
        allWords = allLessons.filter { !$0.isReview }.flatMap { $0.words }
    }

    func unit(containing lessonID: String) -> CourseUnit? {
        units.first { unit in unit.lessons.contains { $0.id == lessonID } }
    }

    /// «Текущий» урок на карте — первый непройденный ПОСЛЕ самого дальнего пройденного.
    /// Так новые уроки, добавленные в уже пройденные разделы, не отбрасывают ученика назад:
    /// они просто становятся открытыми.
    func currentLessonID(completed: Set<String>) -> String? {
        let lastDone = allLessons.lastIndex { completed.contains($0.id) } ?? -1
        if lastDone + 1 < allLessons.count,
           let next = allLessons[(lastDone + 1)...].first(where: { !completed.contains($0.id) }) {
            return next.id
        }
        return allLessons.first { !completed.contains($0.id) }?.id
    }

    func isUnlocked(_ lessonID: String, completed: Set<String>, unlockAll: Bool) -> Bool {
        if unlockAll || completed.contains(lessonID) { return true }
        guard let current = currentLessonID(completed: completed),
              let currentIndex = allLessons.firstIndex(where: { $0.id == current }),
              let index = allLessons.firstIndex(where: { $0.id == lessonID }) else { return false }
        return index <= currentIndex
    }

    /// История раздела открывается, когда пройдены все обычные уроки раздела.
    func isStoryUnlocked(_ unit: CourseUnit, completed: Set<String>, unlockAll: Bool) -> Bool {
        unlockAll || unit.lessons.filter { !$0.isReview }.allSatisfy { completed.contains($0.id) }
    }

    static let levelOrder = ["A1", "A2", "B1", "B2"]

    /// Разделы, которые нужно пройти до цели (уровень включительно).
    func units(upTo goal: String) -> [CourseUnit] {
        let limit = Self.levelOrder.firstIndex(of: goal) ?? (Self.levelOrder.count - 1)
        return units.filter { (Self.levelOrder.firstIndex(of: $0.level) ?? 0) <= limit }
    }

    /// «A1 · раздел 5 из 44» — где ученик сейчас.
    func progressLabel(completed: Set<String>) -> String {
        let level = currentLevel(completed: completed)
        guard let id = currentLessonID(completed: completed), let unit = unit(containing: id) else {
            return "\(level) · курс пройден"
        }
        return "\(level) · раздел \(unit.displayNumber) из \(units.count)"
    }

    /// Описание ученика для ИИ: уровень, пройденные темы, текущая тема и знакомые слова.
    /// Так репетитор опирается на уже изученную грамматику и лексику, а не только на «A1».
    func learnerProfile(completed: Set<String>, knownWords: [String]) -> String {
        let level = currentLevel(completed: completed)
        let currentID = currentLessonID(completed: completed)
        let current = currentID.flatMap { unit(containing: $0) }
        let passed = units.filter { unit in unit.lessons.allSatisfy { completed.contains($0.id) } }

        var lines: [String] = []
        if let current {
            lines.append("Уровень по CEFR: \(level) — ученик на разделе \(current.displayNumber) из \(units.count) курса.")
        } else {
            lines.append("Уровень по CEFR: \(level) — весь курс до B2 пройден.")
        }
        if passed.isEmpty {
            lines.append("Ученик только начинает: знает алфавит и самые первые слова.")
        } else {
            let topics = passed.suffix(8).map { "\($0.title) (\($0.subtitle))" }.joined(separator: "; ")
            lines.append("Уже пройденные темы: \(topics).")
        }
        if let current {
            lines.append("Сейчас изучает: «\(current.title)» — \(current.subtitle).")
        }
        if !knownWords.isEmpty {
            let sample = knownWords.shuffled().prefix(25).joined(separator: ", ")
            lines.append("Знает около \(knownWords.count) слов, например: \(sample).")
        }
        lines.append("Опирайся на пройденную грамматику и знакомые слова; новых слов и конструкций — немного, с переводом.")
        return lines.joined(separator: "\n")
    }

    /// Уровень CEFR, на котором сейчас ученик (по текущему уроку).
    func currentLevel(completed: Set<String>) -> String {
        guard let id = currentLessonID(completed: completed) else { return "B2" }
        return unit(containing: id)?.level ?? "A1"
    }
}
