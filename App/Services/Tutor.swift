import Foundation
import UIKit
import Security

// MARK: - Хранение ключа

enum Keychain {
    private static let fallbackPrefix = "slovicko.fallback."

    static func save(_ value: String, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: fallbackPrefix + key)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            // У переподписанных приложений Keychain иногда недоступен — тогда храним локально.
            UserDefaults.standard.set(value, forKey: fallbackPrefix + key)
        }
    }

    static func read(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data,
           let value = String(data: data, encoding: .utf8) {
            return value
        }
        return UserDefaults.standard.string(forKey: fallbackPrefix + key)
    }
}

// MARK: - Клиент Claude API

enum TutorError: LocalizedError {
    case noKey
    case http(String)
    case refusal
    case empty
    case badJSON

    var errorDescription: String? {
        switch self {
        case .noKey: return "Не задан ключ репетитора. Добавьте его в Профиле → ИИ-репетитор."
        case .http(let message): return message
        case .refusal: return "Модель отказалась отвечать на этот запрос. Попробуйте переформулировать."
        case .empty: return "Пустой ответ. Попробуйте ещё раз."
        case .badJSON: return "Не удалось разобрать урок. Попробуйте ещё раз."
        }
    }
}

/// Где работает встроенный репетитор.
enum TutorProvider: String, CaseIterable, Identifiable {
    case gemini
    case claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gemini: return "Google Gemini — бесплатно"
        case .claude: return "Claude API — платно"
        }
    }
}

/// Модели Gemini. «-latest» — псевдонимы, которые Google сам переключает на новые версии.
enum GeminiModel: String, CaseIterable, Identifiable {
    case flashLatest = "gemini-flash-latest"
    case flashLiteLatest = "gemini-flash-lite-latest"
    case flash38 = "gemini-3.8-flash"
    case flashLite35 = "gemini-3.5-flash-lite"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flashLatest: return "Flash (последняя) — лучше по-словацки"
        case .flashLiteLatest: return "Flash-Lite (последняя) — быстрее"
        case .flash38: return "Gemini 3.8 Flash"
        case .flashLite35: return "Gemini 3.5 Flash-Lite"
        }
    }
}

enum TutorModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opus: return "Opus 5.5 — лучшее качество"
        case .sonnet: return "Sonnet 5.5 — баланс цены и качества"
        case .haiku: return "Haiku 5.5 — самый дешёвый"
        }
    }
}

enum TutorClient {
    static let apiKeyName = "anthropicKey"
    static let geminiKeyName = "geminiKey"
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    /// Выбранный провайдер (выставляется из настроек при запуске и при смене).
    static var provider: TutorProvider = .gemini

    static func keyName(for provider: TutorProvider) -> String {
        provider == .gemini ? geminiKeyName : apiKeyName
    }

    static func hasKey(for provider: TutorProvider) -> Bool {
        !(Keychain.read(keyName(for: provider)) ?? "").isEmpty
    }

    static var hasKey: Bool { hasKey(for: provider) }

    /// Один запрос к репетитору. `content` — блоки ответа целиком,
    /// их нужно без изменений возвращать в историю диалога.
    /// Модель «gemini-…» уходит в Google, остальные — в Anthropic.
    static func send(model: String,
                     system: String,
                     messages: [[String: Any]],
                     schema: [String: Any]? = nil,
                     maxTokens: Int = 8000) async throws -> (text: String, content: [Any]) {
        if model.hasPrefix("gemini") {
            return try await sendGemini(model: model, system: system, messages: messages,
                                        json: schema != nil, maxTokens: maxTokens)
        }
        guard let key = Keychain.read(apiKeyName), !key.isEmpty else { throw TutorError.noKey }

        var outputConfig: [String: Any] = ["effort": "low"]
        if let schema {
            outputConfig["format"] = ["type": "json_schema", "schema": schema]
        }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages,
            "output_config": outputConfig
        ]
        // Если модель откажется отвечать, сервер сам повторит запрос на подходящей модели.
        // У Haiku серверного fallback нет.
        let useFallback = !model.contains("haiku")
        if useFallback {
            body["fallbacks"] = "default"
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if useFallback {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(http.statusCode)"
            throw TutorError.http(message)
        }
        if (json["stop_reason"] as? String) == "refusal" {
            throw TutorError.refusal
        }
        let content = json["content"] as? [Any] ?? []
        let text = content.compactMap { block -> String? in
            guard let b = block as? [String: Any], (b["type"] as? String) == "text" else { return nil }
            return b["text"] as? String
        }.joined()
        guard !text.isEmpty else { throw TutorError.empty }
        return (text, content)
    }

    // MARK: - Google Gemini (generateContent)

    private static func sendGemini(model: String, system: String, messages: [[String: Any]],
                                   json: Bool, maxTokens: Int) async throws -> (text: String, content: [Any]) {
        guard let key = Keychain.read(geminiKeyName), !key.isEmpty else { throw TutorError.noKey }

        // История в формате Claude → формат Gemini: assistant → model, блоки → текст.
        let contents: [[String: Any]] = messages.compactMap { message -> [String: Any]? in
            let role = (message["role"] as? String) == "assistant" ? "model" : "user"
            let text = plainText(message["content"])
            guard !text.isEmpty else { return nil }
            return ["role": role, "parts": [["text": text]]]
        }
        var config: [String: Any] = ["maxOutputTokens": max(maxTokens, 8192)]
        if json {
            config["responseMimeType"] = "application/json"
        }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents,
            "generationConfig": config
        ]

        // Модели Gemini иногда перегружены («high demand»). Повторяем запрос и, если не помогло,
        // переключаемся на другую модель Gemini — ученик этого даже не заметит.
        let candidates = [model] + GeminiModel.allCases.map { $0.rawValue }.filter { $0 != model }
        var lastBusy = "Серверы Gemini сейчас перегружены. Попробуйте через минуту."
        for candidate in candidates {
            for attempt in 0..<2 {
                do {
                    return try await geminiOnce(model: candidate, key: key, body: body)
                } catch let busy as GeminiBusy {
                    lastBusy = busy.message
                    if attempt == 0 {
                        try await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                }
            }
        }
        throw TutorError.http(lastBusy)
    }

    /// Модель временно недоступна (перегрузка, лимит, нет такой модели) — можно попробовать другую.
    private struct GeminiBusy: Error {
        let message: String
    }

    private static func geminiOnce(model: String, key: String,
                                   body: [String: Any]) async throws -> (text: String, content: [Any]) {
        let name = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(name):generateContent") else {
            throw GeminiBusy(message: "Неверное имя модели")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(http.statusCode)"
            let lower = message.lowercased()
            let overloaded = [429, 500, 503, 504].contains(http.statusCode)
                || lower.contains("high demand") || lower.contains("overloaded") || lower.contains("unavailable")
            if overloaded {
                throw GeminiBusy(message: http.statusCode == 429
                    ? "Бесплатный лимит Gemini на сейчас исчерпан. Попробуйте через минуту или завтра."
                    : "Серверы Gemini сейчас перегружены. Попробуйте через минуту.")
            }
            if http.statusCode == 404 {
                throw GeminiBusy(message: "Модель Gemini не найдена. Выберите другую модель в Профиле.")
            }
            throw TutorError.http(geminiHint(status: http.statusCode, message: message))
        }
        if let feedback = json["promptFeedback"] as? [String: Any], feedback["blockReason"] != nil {
            throw TutorError.refusal
        }
        let candidate = (json["candidates"] as? [[String: Any]])?.first
        let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts
            .filter { ($0["thought"] as? Bool) != true }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else {
            if (candidate?["finishReason"] as? String) == "SAFETY" { throw TutorError.refusal }
            throw TutorError.empty
        }
        return (text, [["type": "text", "text": text]])
    }

    /// Понятные подсказки к частым ошибкам Gemini.
    private static func geminiHint(status: Int, message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("location") || lower.contains("region") || lower.contains("country") {
            return "Gemini API недоступен в вашей стране (например, в России). Включите VPN или пользуйтесь кнопками «Открыть в Claude»."
        }
        if status == 429 {
            return "Бесплатный лимит Gemini на сейчас исчерпан. Попробуйте через минуту или завтра."
        }
        if status == 400 && lower.contains("api key") {
            return "Ключ Gemini не подходит. Проверьте, что скопировали его целиком из aistudio.google.com."
        }
        if status == 404 {
            return "Модель не найдена. Выберите другую модель Gemini в Профиле."
        }
        return message
    }

    /// Текст сообщения из истории (строка или блоки Claude).
    static func plainText(_ content: Any?) -> String {
        if let string = content as? String { return string }
        guard let blocks = content as? [Any] else { return "" }
        return blocks.compactMap { block -> String? in
            guard let b = block as? [String: Any], (b["type"] as? String) == "text" else { return nil }
            return b["text"] as? String
        }.joined()
    }

    // MARK: - Готовые сценарии

    static func explainMistake(model: String, exercise: Exercise, userAnswer: String) async throws -> String {
        let system = """
        Ты опытный преподаватель словацкого языка для русскоязычных. \
        Объясняй по-русски, коротко и понятно (не больше 6–7 предложений), \
        опирайся на сходства и различия с русским. Без Markdown-заголовков; **жирный** можно.
        """
        var task = exercise.instruction
        if let template = exercise.template { task += ": \(template)" }
        if !exercise.prompt.isEmpty { task += " (\(exercise.prompt))" }
        if exercise.listening, let audio = exercise.promptAudio { task += " Аудио: «\(audio)»" }
        let user = """
        Задание: \(task)
        Правильный ответ: \(exercise.answer)
        Ответ ученика: \(userAnswer)
        Объясни, в чём ошибка, и какое правило тут работает. Приведи 1–2 похожих примера со словацким и переводом.
        """
        let result = try await send(model: model, system: system,
                                    messages: [["role": "user", "content": user]], maxTokens: 4000)
        return result.text
    }

    static func generateLesson(model: String, topic: String, level: String, profile: String) async throws -> Lesson {
        let pair: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["sk", "ru"],
            "properties": ["sk": ["type": "string"], "ru": ["type": "string"]]
        ]
        let fill: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["text", "answer", "options", "ru", "tip"],
            "properties": [
                "text": ["type": "string"],
                "answer": ["type": "string"],
                "options": ["type": "array", "items": ["type": "string"]],
                "ru": ["type": "string"],
                "tip": ["type": "string"]
            ]
        ]
        let schema: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["title", "words", "sentences", "fills"],
            "properties": [
                "title": ["type": "string"],
                "words": ["type": "array", "items": pair],
                "sentences": ["type": "array", "items": pair],
                "fills": ["type": "array", "items": fill]
            ]
        ]
        let system = """
        Ты методист, который составляет уроки словацкого языка для русскоязычного взрослого, \
        переезжающего в Словакию ради работы и учёбы. Пиши естественный современный литературный словацкий \
        с правильной диакритикой. Переводы — естественный русский.
        """
        let user = """
        Тема: \(topic)
        О ученике:
        \(profile)
        Составь урок:
        - title: короткое название урока по-словацки;
        - words: 8 полезных слов или выражений по теме (sk — в словарной форме, ru — перевод);
        - sentences: 6 предложений по теме уровня \(level), 4–10 слов каждое, без кавычек и скобок;
        - fills: 4 предложения с пропуском: в text ровно один пропуск «___» на месте слова, \
        answer — пропущенное слово, options — 3 НЕВЕРНЫХ, но правдоподобных варианта \
        (другие падежи, лица, виды глагола; не совпадают с answer), ru — перевод всего предложения, tip — одно короткое предложение по-русски: какое правило здесь работает (можно **жирный**).
        Используй лексику и грамматику, подходящие уровню \(level).
        Ответь ТОЛЬКО JSON такого вида, без пояснений:
        {"title": "...", "words": [{"sk": "...", "ru": "..."}], "sentences": [{"sk": "...", "ru": "..."}], \
        "fills": [{"text": "... ___ ...", "answer": "...", "options": ["...", "...", "..."], "ru": "...", "tip": "..."}]}
        """
        let result = try await send(model: model, system: system,
                                    messages: [["role": "user", "content": user]],
                                    schema: schema, maxTokens: 8000)
        struct Generated: Decodable {
            var title: String
            var words: [WordPair]
            var sentences: [SentencePair]
            var fills: [FillItem]
        }
        var raw = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}") {
            raw = String(raw[start...end])   // модель могла обернуть JSON в ```json … ```
        }
        guard let data = raw.data(using: .utf8),
              let g = try? JSONDecoder().decode(Generated.self, from: data),
              !g.words.isEmpty else {
            throw TutorError.badJSON
        }
        let fills = g.fills.filter { $0.text.contains("___") && !$0.answer.isEmpty }
        return Lesson(id: "ai-\(UUID().uuidString)", title: g.title,
                      words: g.words, sentences: g.sentences, fills: fills)
    }
}


// MARK: - «Открыть в Claude»

/// Открывает приложение Claude / claude.ai с готовым заданием. Работает в рамках
/// подписки Claude, без API-ключа. Текст задания ещё и копируется в буфер обмена —
/// на случай, если поле ввода откроется пустым.
enum ClaudeLink {
    static func open(_ prompt: String) {
        UIPasteboard.general.string = prompt
        var components = URLComponents(string: "https://claude.ai/new")
        components?.queryItems = [URLQueryItem(name: "q", value: prompt)]
        if let url = components?.url {
            UIApplication.shared.open(url)
        }
    }

    static func conversation(_ scenario: Scenario, profile: String,
                             mistakes: [String], review: [String]) -> String {
        var text = """
        Давай поупражняемся в словацком. Ты — дружелюбный репетитор словацкого для русскоязычного, \
        который переезжает в Словакию ради работы и учёбы. Обо мне:
        \(profile)
        Сценарий: \(scenario.brief)
        Правила: веди диалог по-словацки на моём уровне, по одному вопросу за раз. \
        После каждой своей реплики — строка «---», перевод на русский, а если в моём сообщении были ошибки — \
        «✏️ Исправления:» в виде «неправильно → правильно» с коротким объяснением по-русски.
        """
        if !mistakes.isEmpty {
            text += "\nОбязательно используй слова, в которых я ошибаюсь: \(mistakes.joined(separator: ", "))."
        }
        if !review.isEmpty {
            text += "\nПо возможности используй и слова, которые мне пора повторить: \(review.joined(separator: ", "))."
        }
        text += "\nНачни первым."
        return text
    }

    static func wordsPractice(mistakes: [WordPair], review: [WordPair], profile: String) -> String {
        let format: ([WordPair]) -> String = { $0.map { "\($0.sk) — \($0.ru)" }.joined(separator: "; ") }
        var text = "Я учу словацкий, мой родной язык — русский.\n\(profile)"
        if !mistakes.isEmpty {
            text += "\nСлова, в которых я ошибался (первыми — где ошибок больше): \(format(mistakes))."
        }
        if !review.isEmpty {
            text += "\nСлова, которые мне пора повторить: \(format(review))."
        }
        text += """

        Проведи со мной тренировку: по одному заданию за раз (перевод фраз в обе стороны, вставь слово \
        в правильной форме, составь предложение)\(mistakes.isEmpty ? "" : "; больше всего внимания — словам с ошибками"). \
        Жди моего ответа, проверяй его и объясняй ошибки по-русски. Начни с первого задания.
        """
        return text
    }

    static func explain(_ exercise: Exercise, userAnswer: String) -> String {
        var task = exercise.instruction
        if let template = exercise.template { task += ": \(template)" }
        if !exercise.prompt.isEmpty { task += " (\(exercise.prompt))" }
        if exercise.listening, let audio = exercise.promptAudio { task += " Аудио: «\(audio)»" }
        return """
        Я учу словацкий, мой родной язык — русский. Объясни по-русски коротко и понятно, в чём моя ошибка \
        и какое правило тут работает. Приведи 1–2 похожих примера на словацком с переводом.
        Задание: \(task)
        Правильный ответ: \(exercise.answer)
        Мой ответ: \(userAnswer)
        """
    }
}
