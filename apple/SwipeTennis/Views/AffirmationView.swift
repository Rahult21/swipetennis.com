import SwiftUI

struct AffirmationView: View {
  private enum Page { case card, quiz, results, progress }
  let owner: String
  @Environment(\.dismiss) private var dismiss
  @State private var progress: AffirmationProgress
  @State private var deck: [Affirmation]
  @State private var page = Page.card
  @State private var questions: [Affirmation] = []
  @State private var answers: [String] = []
  @State private var choice: String?
  @State private var missed: [Affirmation] = []
  @State private var number = 0

  init(owner: String) {
    self.owner = owner
    let saved = AffirmationProgress.load(owner)
    _progress = State(initialValue: saved)
    var cards = Affirmation.deck.shuffled()
    if cards.first?.id == saved.lastCard { cards.swapAt(0, 1) }
    _deck = State(initialValue: cards)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          switch page {
          case .card: cardView(deck[0])
          case .quiz: questionView(questions[number])
          case .results: results
          case .progress: records
          }
        }
        .frame(maxWidth: 540, alignment: .leading)
        .padding(20).frame(maxWidth: .infinity)
      }
      .id(page == .quiz ? "quiz-\(number)" : "\(page)-\(deck[0].id)")
      .navigationTitle("Affirmations").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }.buttonStyle(.plain)
        }
      }
      .courtMenuSurface()
    }
    .onAppear { rememberCard() }
  }

  private func rememberCard() {
    progress.lastCard = deck[0].id
    progress.save(owner)
  }

  private func show(_ card: Affirmation) {
    deck = [card] + deck.filter { $0.id != card.id }
    rememberCard()
    page = .card
  }

  private func nextCard() {
    let previous = deck.removeFirst()
    deck.append(previous)
    rememberCard()
  }

  private func startQuiz() {
    questions = progress.round()
    missed = []
    number = 0
    choice = nil
    answers = questions[0].alternatives.shuffled()
    page = .quiz
  }

  private func action(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
    Button(action: perform) {
      Label(title, systemImage: icon).font(.headline).padding(15)
        .frame(maxWidth: .infinity).foregroundStyle(TennisTheme.courtside)
        .background(TennisTheme.ball, in: RoundedRectangle(cornerRadius: 16))
    }.buttonStyle(.plain)
  }

  private var progressLink: some View {
    Button { page = .progress } label: {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("My progress").bold()
          Spacer()
          Text("\(progress.mastered) of \(Affirmation.deck.count) mastered").font(.subheadline)
          Image(systemName: "chevron.right").font(.caption)
        }
        ProgressView(value: Double(progress.mastered), total: Double(Affirmation.deck.count))
      }.padding(.vertical, 8).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier("affirmationProgress")
  }

  @ViewBuilder private func cardView(_ card: Affirmation) -> some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack {
        Image(systemName: "tennisball.fill")
        Text(card.title.uppercased()).tracking(1.3).font(.caption.bold())
        Spacer()
        if progress[card].mastered { Label("Mastered", systemImage: "checkmark.seal.fill").font(.caption.bold()) }
      }.foregroundStyle(TennisTheme.green)
      Text(card.line).font(.system(.title, design: .serif, weight: .semibold))
        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("affirmationLine")
      Divider().overlay(TennisTheme.green.opacity(0.3))
      VStack(alignment: .leading, spacing: 7) {
        Label("Try it on court", systemImage: "scope").font(.headline)
        Text(card.drill).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(24).frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(TennisTheme.courtside)
    .background(Color(red: 0.98, green: 0.97, blue: 0.89), in: RoundedRectangle(cornerRadius: 24))
    action("Next card", "shuffle", perform: nextCard)
    Button(action: startQuiz) {
      Label("Mental toughness quiz · 5 questions", systemImage: "checklist")
        .frame(maxWidth: .infinity).padding(.vertical, 5)
    }.accessibilityIdentifier("affirmationQuiz")
    progressLink
  }

  private func questionView(_ card: Affirmation) -> some View {
    Group {
      Text("Question \(number + 1) of \(questions.count)").bold().foregroundStyle(TennisTheme.ball)
      Text(card.question).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
      ForEach(answers, id: \.self) { answer in
        let correct = answer == card.answer
        Button {
          guard choice == nil else { return }
          choice = answer
          if !correct { missed.append(card) }
          progress.record(card, correct: correct)
          progress.save(owner)
        } label: {
          HStack {
            Text(answer).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if choice != nil && (correct || choice == answer) {
              Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(correct ? TennisTheme.ball : TennisTheme.clay)
                .accessibilityLabel(correct ? "Correct" : "Incorrect")
            }
          }.padding(16).background(TennisTheme.panel, in: RoundedRectangle(cornerRadius: 15))
          .overlay(RoundedRectangle(cornerRadius: 15).stroke(choice != nil && correct ? TennisTheme.ball : .white.opacity(0.25)))
        }.buttonStyle(.plain).allowsHitTesting(choice == nil).accessibilityIdentifier("affirmationAnswer")
      }
      if let choice {
        VStack(alignment: .leading, spacing: 8) {
          Text(choice == card.answer ? "Correct · \(card.title)" : "Review · \(card.title)").font(.headline)
            .foregroundStyle(TennisTheme.ball)
          Text(card.drill)
        }
        action(number + 1 == questions.count ? "See results" : "Next question", "arrow.right") {
          if number + 1 == questions.count { page = .results }
          else {
            number += 1
            answers = questions[number].alternatives.shuffled()
            self.choice = nil
          }
        }.accessibilityIdentifier("affirmationContinue")
      }
    }
  }

  @ViewBuilder private var results: some View {
    Text("Quiz results").font(.title.bold())
    Text("\(questions.count - missed.count) of \(questions.count) correct").font(.title2.bold()).foregroundStyle(TennisTheme.ball)
    Text("This score reflects your choices in these situations. Try one cue in your next match and notice how you respond under pressure.")
    if !missed.isEmpty {
      Text("Revisit these cards").font(.headline)
      ForEach(missed) { card in Button(card.title) { show(card) } }
    }
    progressLink
    action("Back to cards", "rectangle.stack") { page = .card }
  }

  @ViewBuilder private var records: some View {
    Text("My progress").font(.title.bold())
    Text("Answer a card correctly twice in a row across quizzes to master it. A miss returns it to practice. Your progress is saved on this device.")
    action("Back to cards", "rectangle.stack") { page = .card }
    ForEach(Affirmation.deck) { card in
      let record = progress[card]
      Button { show(card) } label: {
        HStack(spacing: 12) {
          Image(systemName: record.mastered ? "checkmark.seal.fill" : "circle")
            .foregroundStyle(record.mastered ? TennisTheme.ball : Color.secondary)
          VStack(alignment: .leading, spacing: 3) {
            Text(card.title).font(.headline)
            Text(record.attempts == 0 ? "New" : record.mastered ? "Mastered" : "Practicing · \(record.streak) of 2 correct in a row")
              .font(.subheadline).foregroundStyle(.white.opacity(0.82))
          }
          Spacer()
          Image(systemName: "chevron.right")
        }.frame(minHeight: 48).contentShape(Rectangle())
      }.buttonStyle(.plain)
    }
  }
}
