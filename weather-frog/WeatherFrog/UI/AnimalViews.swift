import SwiftUI

/// One animal with its names underneath.
struct AnimalCard: View {
    var animal: Animal
    var mood: FrogMood
    var delay: Double = 0

    @State private var bobbing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let image = SpriteStore.image(for: animal, mood: mood) {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(systemName: "pawprint.fill").font(.largeTitle).frame(height: 120)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 5, y: 5)
            .offset(y: bobbing ? -5 : 0)
            .rotationEffect(.degrees(bobbing ? -1 : 0))
            .accessibilityHidden(true)

            VStack(spacing: 0) {
                Text(animal.common).font(.subheadline.weight(.semibold))
                Text(animal.latin).font(.footnote).italic()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
            if animal.isWildcard {
                Text("Today's wildcard")
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(Color(red: 0.23, green: 0.16, blue: 0))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Color(red: 1, green: 0.84, blue: 0.29), in: Capsule())
                    .shadow(color: .clear, radius: 0)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
        .frame(maxWidth: 190)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(animal.common), \(animal.latin)\(animal.isWildcard ? ", today's wildcard" : "")")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true).delay(delay)) {
                bobbing = true
            }
        }
    }
}

/// The hour's animals, two per row.
struct AnimalGroup: View {
    var animals: [Animal]
    var mood: FrogMood

    var body: some View {
        let rows = stride(from: 0, to: animals.count, by: 2).map { Array(animals[$0..<min($0 + 2, animals.count)]) }
        VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { index, animal in
                        AnimalCard(animal: animal, mood: mood, delay: Double(rowIndex * 2 + index) * 0.6)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}
