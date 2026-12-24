import SwiftUI
import UIKit

/// The "Animal album" button on the "Meet today's animals" card. It opens the album as a sheet.
struct AlbumButton: View {
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label(AnimalAlbum.title, systemImage: "books.vertical.fill")
                .font(.body.weight(.semibold))
                .frame(minHeight: 36)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .sheet(isPresented: $showing) {
            AlbumView()
                .presentationDetents([.large])
        }
    }
}

/// Every animal, and every wild place with its four secret spots. Words and rules: AnimalAlbum.
struct AlbumView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var shownAnimal: Animal?

    private let animalColumns = [GridItem(.adaptive(minimum: 132), spacing: 10, alignment: .top)]
    private let mapColumns = [GridItem(.adaptive(minimum: 240), spacing: 10, alignment: .top)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(AnimalAlbum.intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(AnimalAlbum.animalsHeading)
                        .font(.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: animalColumns, spacing: 10) {
                        ForEach(AnimalAlbum.pages()) { page in
                            if model.seenAnimals.contains(page.animal.id) {
                                metTile(page.animal)
                            } else {
                                unmetTile(page.animal, landscape: page.landscape)
                            }
                        }
                    }

                    Text(AnimalAlbum.mapHeading)
                        .font(.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 8)
                    Text(AnimalAlbum.mapIntro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: mapColumns, spacing: 10) {
                        ForEach(AnimalLibrary.landscapes) { land in
                            SpotMapRow(landscape: land, spots: model.albumSpots)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(AnimalAlbum.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $shownAnimal) { animal in
            LearnMoreView(animal: animal)
                .presentationDetents([.large])
        }
    }

    /// An animal that has visited: its picture and both names. A tap opens Learn more.
    private func metTile(_ animal: Animal) -> some View {
        Button {
            shownAnimal = animal
        } label: {
            VStack(spacing: 4) {
                AnimalPicture(animal: animal, cell: 0, size: 72)
                Text(animal.common)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(animal.latin)
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .albumTile()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(animal.common), \(animal.latin)")
        .accessibilityHint("Opens Learn more")
        .accessibilityAddTraits(.isButton)
    }

    /// An animal that has not visited yet: the same picture as a grey shape, and where it lives.
    private func unmetTile(_ animal: Animal, landscape: Landscape) -> some View {
        VStack(spacing: 4) {
            Color.gray.opacity(0.55)
                .frame(width: 72, height: 72)
                .mask { AnimalPicture(animal: animal, cell: 0, size: 72) }
                .accessibilityHidden(true)
            Text(AnimalAlbum.unmet)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(AnimalAlbum.livesIn(landscape))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .albumTile()
        .accessibilityElement(children: .combine)
    }
}

/// One wild place on the secret spot map: its picture with four dots where the spots are, its name,
/// and the spots found there by name.
struct SpotMapRow: View {
    var landscape: Landscape
    var spots: [String: [Int]]

    private static let pictureHeight: CGFloat = 92
    private static let dotSize: CGFloat = 16

    var body: some View {
        let dots = AnimalAlbum.dots(for: landscape, in: spots)
        let line = AnimalAlbum.foundLine(for: landscape, in: spots)
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    if let image = SpriteStore.landscapeImage(id: landscape.id) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: Self.pictureHeight)
                            .clipped()
                    } else {
                        Color(.tertiarySystemFill)
                    }
                    ForEach(0..<AnimalAlbum.spotCount, id: \.self) { index in
                        Circle()
                            .fill(dots[index] ? Color(red: 1.0, green: 0.84, blue: 0.29) : Color.black.opacity(0.35))
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .frame(width: Self.dotSize, height: Self.dotSize)
                            .shadow(color: .black.opacity(0.45), radius: 1)
                            .position(x: geo.size.width * Self.spotX(landscape, index),
                                      y: Self.pictureHeight - 8 - Self.dotSize / 2)
                    }
                }
            }
            .frame(height: Self.pictureHeight)
            .clipped()
            Text(landscape.title)
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            Text(line)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(landscape.title). \(line)")
    }

    /// How far across the picture a spot sits (0 to 1); evenly spread when the landscape does not say.
    static func spotX(_ landscape: Landscape, _ index: Int) -> CGFloat {
        if landscape.spots.indices.contains(index) {
            return CGFloat(min(max(landscape.spots[index].x, 0.04), 0.96))
        }
        return (CGFloat(index) + 0.5) / CGFloat(AnimalAlbum.spotCount)
    }
}

private extension View {
    /// The rounded card every album tile sits on.
    func albumTile() -> some View {
        self
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .top)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
