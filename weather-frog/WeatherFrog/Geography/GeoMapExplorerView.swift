import SwiftUI

// Geography Animals: the map explorer (W6, spec 3.1). The country map with pinch, drag and + / - / "Whole country";
// tap a region, place or line and a card under the map shows its name, kind, capital and band text. Under the map
// the same things are listed, each row doing what a tap does. b4: layer switches and the coordinates of a tap.

struct GeoMapExplorerView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore

    @State private var selected: GeoMapTarget?
    @State private var tappedAt: GeoLonLat?
    @State private var b4Layers: GeoMapLayers = .all

    init(country: GeoCountry) { self.country = country }

    private var band: GeoBand { store.band ?? .b1 }
    private var layers: GeoMapLayers { band == .b4 ? b4Layers : GeoMapLayers.forBand(band) }

    private var regions: [GeoRegion] { layers.contains(.regions) ? country.map.regions : [] }
    private var places: [GeoPlace] { layers.contains(.places) ? country.map.places.filter { $0.shows(band) } : [] }
    private var lines: [GeoLine] { layers.contains(.lines) ? country.map.lines.filter { $0.shows(band) } : [] }

    var body: some View {
        ScrollView {
            // Lazy, so the marker at the end of the list appears only when the child scrolls to it (2.3).
            LazyVStack(alignment: .leading, spacing: 16) {
                GeoMapView(country: country, band: band, layers: layers, highlight: selected, onTap: tap)
                    .padding(.horizontal)

                if band == .b4 { layerSwitches }

                if let tappedAt, band == .b4 {
                    Label(GeoMapView.degreeText(tappedAt.lat, east: false) + ", " + GeoMapView.degreeText(tappedAt.lon, east: true),
                          systemImage: "scope")
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal)
                        .accessibilityLabel("Latitude and longitude: " + GeoMapView.coordinateText(tappedAt))
                }

                if let card = GeoMapExplorer.card(for: selected, in: country, band: band) {
                    infoCard(card)
                        .padding(.horizontal)
                } else {
                    Text(band == .b1 ? "Tap the map." : "Tap a place on the map, or pick one from the list.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }

                list
                    .padding(.horizontal)

                // Reaching the end of the list counts as exploring the map part (spec 2.3).
                Color.clear.frame(height: 1)
                    .onAppear { store.markSeen("map", in: country.iso2, need: country.stamp?.need ?? 5) }
            }
            .padding(.vertical)
        }
        .navigationTitle("Map")
    }

    // MARK: Taps

    private func tap(_ hit: GeoMapHit) {
        tappedAt = hit.lonlat
        let target: GeoMapTarget?
        if let p = hit.place { target = .place(p.id) }
        else if let l = hit.line { target = .line(l.id) }
        else if let r = hit.region { target = .region(r.id) }
        else { target = nil }
        select(target)
    }

    private func select(_ target: GeoMapTarget?) {
        selected = target
        if let card = GeoMapExplorer.card(for: target, in: country, band: band) {
            AccessibilityNotification.Announcement(card.name).post()
        }
    }

    // MARK: Pieces

    private func infoCard(_ card: GeoMapExplorer.Card) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.name).font(.title3.weight(.bold))
            if !card.kind.isEmpty {
                Text(card.kind).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let capital = card.capital {
                Label("Capital: \(capital)", systemImage: "star.fill")
                    .font(.subheadline)
            }
            if !card.text.isEmpty {
                Text(card.text).font(band == .b1 ? .title3 : .body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if band <= .b2, !card.text.isEmpty {
                ReadItButton(id: "geo-map-\(card.id)", parts: { [card.name, card.text] })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var layerSwitches: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(GeoMapLayers.switches, id: \.name) { item in
                    let on = b4Layers.contains(item.layer)
                    Button {
                        if on { b4Layers.remove(item.layer) } else { b4Layers.insert(item.layer) }
                    } label: {
                        Label(item.name, systemImage: on ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(on ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal)
        }
    }

    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !regions.isEmpty {
                Text("Regions").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(regions) { r in row(r.name, detail: GeoMapSupport.kindWord(r.kind), target: .region(r.id)) }
            }
            if !places.isEmpty {
                Text("Places").font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
                ForEach(places) { p in row(p.name, detail: GeoMapSupport.kindWord(p.kind), target: .place(p.id)) }
            }
            if !lines.isEmpty {
                Text("Rivers and mountains").font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
                ForEach(lines) { l in row(l.name, detail: GeoMapSupport.kindWord(l.kind), target: .line(l.id)) }
            }
        }
    }

    private func row(_ name: String, detail: String, target: GeoMapTarget) -> some View {
        Button { select(target) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.semibold))
                    if band >= .b2 {
                        Text(detail.components(separatedBy: ":").first ?? detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected == target { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == target ? .isSelected : [])
    }
}

/// The pure part of the explorer, for tests.
enum GeoMapExplorer {
    struct Card: Equatable {
        var id: String
        var name: String
        var kind: String
        var capital: String?
        var text: String
    }

    /// What the card under the map says for a target, from the country file only.
    static func card(for target: GeoMapTarget?, in country: GeoCountry, band: GeoBand) -> Card? {
        guard let target else { return nil }
        switch target {
        case .region(let id):
            guard let r = country.map.regions.first(where: { $0.id == id }) else { return nil }
            return Card(id: "region-\(id)", name: r.name, kind: GeoMapSupport.kindWord(r.kind),
                        capital: r.capital, text: GeoMapSupport.opt(r.text)?.text(band) ?? "")
        case .place(let id):
            guard let p = country.map.places.first(where: { $0.id == id }) else { return nil }
            return Card(id: "place-\(id)", name: p.name, kind: GeoMapSupport.kindWord(p.kind), capital: nil,
                        text: GeoMapSupport.opt(p.text)?.text(band) ?? "")
        case .line(let id):
            guard let l = country.map.lines.first(where: { $0.id == id }) else { return nil }
            return Card(id: "line-\(id)", name: l.name, kind: GeoMapSupport.kindWord(l.kind), capital: nil,
                        text: GeoMapSupport.opt(l.text)?.text(band) ?? "")
        }
    }
}
