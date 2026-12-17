import SwiftUI

/// The app is for children, so every link out of it first asks a grown-up to solve a small multiplication.
enum GrownUpGate {
    struct Problem: Equatable {
        var a: Int
        var b: Int
        var answer: Int { a * b }
        var question: String { "What is \(a) × \(b)?" }
    }

    /// Two numbers from 6 to 9.
    static func randomProblem() -> Problem {
        Problem(a: Int.random(in: 6...9), b: Int.random(in: 6...9))
    }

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
    var url: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var problem = GrownUpGate.randomProblem()
    @State private var typed = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("Ask a grown-up", systemImage: "person.2.fill")
                    .font(.title2.weight(.bold))
                Text("This button opens a web page outside the app. A grown-up can type the answer to open it.")
                Text(problem.question)
                    .font(.title.weight(.semibold))
                    .accessibilityLabel("What is \(problem.a) times \(problem.b)?")
                TextField("Answer", text: $typed)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2)
                    .focused($focused)
                    .onSubmit { submit() }
                if wrong {
                    Text(GrownUpGate.wrongAnswer)
                        .foregroundStyle(.red)
                        .font(.headline)
                }
                Button {
                    submit()
                } label: {
                    Text("Open the page")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("For grown-ups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        if GrownUpGate.check(typed, for: problem) {
            dismiss()
            openURL(url)
        } else {
            wrong = true
            typed = ""
            problem = GrownUpGate.randomProblem()
        }
    }
}
