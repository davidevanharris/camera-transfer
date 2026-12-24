import SwiftUI

/// The app is for children, so every link out of it first asks a grown-up to solve a small multiplication.
enum GrownUpGate {
    struct Problem: Equatable {
        var a: Int
        var b: Int
        var answer: Int { a * b }
        /// Written in words, so it has to be read as well as worked out.
        var question: String { "What is \(GrownUpGate.words(a)) times \(GrownUpGate.words(b))?" }
    }

    /// A two-digit number times a one-digit number: quick for a grown-up, not something a young child does
    /// by accident or knows from a times table.
    static func randomProblem() -> Problem {
        var a = Int.random(in: 13...29)
        if a % 10 == 0 { a += 3 }
        return Problem(a: a, b: Int.random(in: 6...9))
    }

    static func words(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    /// After this many wrong answers in a row the check rests for a while.
    static let triesBeforeRest = 3
    static let restSeconds = 30
    static let resting = "Too many tries. Wait a little, then ask a grown-up."

    /// True only when the typed text is the right whole number (spaces around it are fine).
    static func check(_ typed: String, for problem: Problem) -> Bool {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed) else { return false }
        return value == problem.answer
    }

    static let wrongAnswer = "Not quite. Ask a grown-up to help."
}

/// A link that opens only after the grown-up check.
struct GrownUpLink: View {
    var title: String
    var url: URL?
    var systemImage: String = "arrow.up.right.square"

    @State private var showingGate = false

    var body: some View {
        if let url = url {
            Button {
                showingGate = true
            } label: {
                Label(title, systemImage: systemImage)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Asks a grown-up first, then opens a web page")
            .sheet(isPresented: $showingGate) {
                GrownUpGateView(url: url)
            }
        } else {
            Text(title)
        }
    }
}

extension GrownUpLink {
    init(_ title: String, address: String?, systemImage: String = "arrow.up.right.square") {
        self.title = title
        self.url = address.flatMap { URL(string: $0) }
        self.systemImage = systemImage
    }
}

struct GrownUpGateView: View {
    /// The page to open once the check is passed; nil when something else happens instead (see `onPass`).
    var url: URL?
    var explanation = "This button opens a web page outside the app. A grown-up can type the answer to open it."
    var action = "Open the page"
    var onPass: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var problem = GrownUpGate.randomProblem()
    @State private var typed = ""
    @State private var wrong = false
    @State private var misses = 0
    @State private var restingUntil: Date?
    @FocusState private var focused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            // Scrolls, so the button is still reachable above the keypad at large text sizes.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Ask a grown-up", systemImage: "person.2.fill")
                        .font(.title2.weight(.bold))
                    Text(explanation)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(problem.question)
                        .font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Answer", text: $typed)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.title2)
                        .focused($focused)
                        .onSubmit { submit() }
                    if restingUntil != nil {
                        Text(GrownUpGate.resting)
                            .foregroundStyle(.red)
                            .font(.headline)
                    } else if wrong {
                        Text(GrownUpGate.wrongAnswer)
                            .foregroundStyle(.red)
                            .font(.headline)
                    }
                    Button {
                        submit()
                    } label: {
                        Text(action)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(restingUntil != nil || typed.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("For grown-ups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }
                }
            }
            // On an iPad the keypad floats over the sheet and hides its title, so it waits for a tap there.
            .onAppear { focused = sizeClass == .compact }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemBackground))
    }

    private func submit() {
        if let until = restingUntil {
            guard Date() >= until else { typed = ""; return }
            restingUntil = nil
        }
        if GrownUpGate.check(typed, for: problem) {
            dismiss()
            if let url { openURL(url) }
            onPass?()
        } else {
            wrong = true
            typed = ""
            problem = GrownUpGate.randomProblem()
            focused = true   // keep the keypad up for the next try
            misses += 1
            if misses >= GrownUpGate.triesBeforeRest {
                misses = 0
                let until = Date().addingTimeInterval(Double(GrownUpGate.restSeconds))
                restingUntil = until
                Task {
                    try? await Task.sleep(for: .seconds(GrownUpGate.restSeconds))
                    if restingUntil == until { restingUntil = nil; wrong = false }
                }
            }
        }
    }
}

/// The system share sheet, shown only after the grown-up check.
struct ShareSheet: UIViewControllerRepresentable {
    var text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
