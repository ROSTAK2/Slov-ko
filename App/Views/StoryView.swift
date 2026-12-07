import SwiftUI

/// История-диалог: реплики появляются по одной (с озвучкой), между ними — вопросы на понимание.
struct StoryView: View {
    @EnvironmentObject var store: ProgressStore
    @Environment(\.dismiss) private var dismiss
    let story: Story

    @State private var shown = 0
    @State private var answered: Set<Int> = []
    @State private var wrongTry: [Int: String] = [:]
    @State private var openTranslations: Set<Int> = []
    @State private var finished = false
    @State private var rewarded = false
    @State private var shakes: [Int: CGFloat] = [:]
    @State private var mistakes = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            if finished {
                completeView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(story.title).font(.title2.weight(.heavy))
                                Text(story.titleRu).font(.subheadline).foregroundColor(.secondary)
                            }
                            .padding(.bottom, 6)
                            ForEach(0..<shown, id: \.self) { index in
                                stepView(index)
                                    .id(index)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            Color.clear.frame(height: 20).id("bottom")
                        }
                        .padding(20)
                    }
                    .onChange(of: shown) { _ in
                        withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                footer
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .roundedDesign()
        .onAppear {
            if shown == 0 { advance() }
        }
    }

    // MARK: - Части экрана

    private var header: some View {
        HStack(spacing: 14) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3.weight(.bold)).foregroundColor(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemGray5))
                    Capsule()
                        .fill(Theme.orange)
                        .frame(width: max(16, geo.size.width * progress))
                        .animation(.spring(response: 0.4), value: progress)
                }
            }
            .frame(height: 16)
            Image(systemName: "book.fill").foregroundColor(Theme.orange)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var progress: Double {
        story.steps.isEmpty ? 1 : Double(shown) / Double(story.steps.count)
    }

    private var waitingForAnswer: Bool {
        shown > 0 && story.steps[shown - 1].isQuestion && !answered.contains(shown - 1)
    }

    @ViewBuilder
    private var footer: some View {
        if !waitingForAnswer {
            Button(shown >= story.steps.count ? "ЗАВЕРШИТЬ" : "ДАЛЕЕ") { advance() }
                .buttonStyle(ChunkyButtonStyle(color: Theme.orange))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func stepView(_ index: Int) -> some View {
        let step = story.steps[index]
        if step.isQuestion {
            questionCard(index, step)
        } else {
            lineBubble(index, step)
        }
    }

    private func lineBubble(_ index: Int, _ step: StoryStep) -> some View {
        let speaker = step.speaker ?? ""
        let color = Self.color(for: speaker)
        let sk = step.sk ?? ""
        return HStack(alignment: .top, spacing: 10) {
            Text(String(speaker.prefix(1)))
                .font(.headline.weight(.heavy))
                .foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(color))
            VStack(alignment: .leading, spacing: 6) {
                if !speaker.isEmpty {
                    Text(speaker).font(.caption.weight(.heavy)).foregroundColor(color)
                }
                HintedText(words: HintDictionary.words(sk, slovak: true), slovak: true,
                           font: .title3.weight(.semibold))
                HStack(spacing: 14) {
                    Button {
                        Speech.shared.speak(sk, pitch: Self.pitch(for: speaker))
                    } label: {
                        Label("Ещё раз", systemImage: "speaker.wave.2.fill")
                    }
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            if openTranslations.contains(index) {
                                openTranslations.remove(index)
                            } else {
                                openTranslations.insert(index)
                            }
                        }
                    } label: {
                        Label("Перевод", systemImage: "character.book.closed")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(Theme.blue)
                .buttonStyle(.plain)
                if openTranslations.contains(index), let ru = step.ru {
                    Text(ru)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(color.opacity(0.35), lineWidth: 1.5))
        }
    }

    private func questionCard(_ index: Int, _ step: StoryStep) -> some View {
        let answer = step.answer ?? ""
        let options = ((step.options ?? []) + [answer]).sorted()
        let done = answered.contains(index)
        return VStack(alignment: .leading, spacing: 12) {
            Label(step.question ?? "", systemImage: "questionmark.bubble.fill")
                .font(.headline)
                .foregroundColor(Theme.orange)
            ForEach(options, id: \.self) { option in
                let isAnswer = option == answer
                let isWrong = wrongTry[index] == option
                let tint: Color = done && isAnswer ? Theme.green : (isWrong ? Theme.red : Color(.systemGray4))
                Button {
                    choose(option, answer: answer, index: index)
                } label: {
                    HStack {
                        Text(option)
                            .font(.body.weight(.semibold))
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if done && isAnswer {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.green)
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(tint == Color(.systemGray4) ? Color(.secondarySystemGroupedBackground) : tint.opacity(0.12))
                    )
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint, lineWidth: 2))
                }
                .buttonStyle(PressScale())
                .disabled(done)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.orange.opacity(0.08)))
        .modifier(Shake(amount: 8, shakes: 3, animatableData: shakes[index] ?? 0))
    }

    private var completeView: some View {
        ZStack {
            VStack(spacing: 20) {
                Spacer()
                Text("📖").font(.system(size: 90))
                Text("История прочитана!")
                    .font(.largeTitle.weight(.heavy))
                Text(verbatim: "+\(xp) XP")
                    .font(.title2.weight(.heavy))
                    .foregroundColor(Theme.gold)
                if mistakes == 0 {
                    Text("Все ответы с первой попытки 🎯")
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("ПРОДОЛЖИТЬ") { dismiss() }
                    .buttonStyle(ChunkyButtonStyle(color: Theme.green))
                    .padding(20)
            }
            ConfettiView().ignoresSafeArea()
        }
    }

    // MARK: - Логика

    private var xp: Int { mistakes == 0 ? 15 : 10 }

    private func advance() {
        guard shown < story.steps.count else {
            finish()
            return
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            shown += 1
        }
        let step = story.steps[shown - 1]
        if !step.isQuestion, let sk = step.sk {
            Speech.shared.speak(sk, pitch: Self.pitch(for: step.speaker ?? ""))
        }
    }

    private func choose(_ option: String, answer: String, index: Int) {
        guard !answered.contains(index) else { return }
        if option == answer {
            Haptics.success()
            SoundFX.shared.play(.correct)
            withAnimation(.easeOut(duration: 0.2)) {
                answered.insert(index)
                wrongTry[index] = nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { advance() }
        } else {
            mistakes += 1
            Haptics.error()
            SoundFX.shared.play(.wrong)
            wrongTry[index] = option
            withAnimation(.linear(duration: 0.4)) {
                shakes[index, default: 0] += 1
            }
        }
    }

    private func finish() {
        guard !finished else { return }
        withAnimation { finished = true }
        if !rewarded {
            rewarded = true
            SoundFX.shared.play(.complete)
            Haptics.success()
            store.completeStory(story, xp: xp)
        }
    }

    // MARK: - Голоса и цвета персонажей

    private static func seed(_ name: String) -> Int {
        name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
    }

    static func pitch(for speaker: String) -> Float {
        guard !speaker.isEmpty else { return 1 }
        let pitches: [Float] = [0.85, 1.0, 1.15, 0.92, 1.25]
        return pitches[seed(speaker) % pitches.count]
    }

    static func color(for speaker: String) -> Color {
        Theme.unitColors[seed(speaker) % Theme.unitColors.count]
    }
}
