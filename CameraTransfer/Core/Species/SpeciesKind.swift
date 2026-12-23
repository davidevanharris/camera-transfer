import Foundation

// The general kind of an animal (bird, mammal, reptile, amphibian, fish, insect) from the species model's taxonomy:
// a pure mapping from a label's seven rank names (kingdom ... species, as `SpeciesLabel.ranks` and
// `SpeciesEvidence.lineage` hold them) to `WildlifeKind`. Shared by the Wildlife Log and Cull. Unit-tested.

extension WildlifeKind {
    /// The general kind from the taxonomy (class, then order), nil when it names none of the kinds or is not an animal.
    /// The source has no class Reptilia: lizards and snakes sit under the class Squamata (order empty), turtles
    /// Testudines, crocodiles Crocodylia (docs/SPECIES-ID.md).
    static func from(lineage: [String]) -> WildlifeKind? {
        guard lineage.count >= 4, lineage[0] == "Animalia" else { return nil }
        switch lineage[2] {
        case "Aves": return .bird
        case "Mammalia": return .mammal
        case "Reptilia", "Squamata", "Testudines", "Crocodylia", "Sphenodontia", "Rhynchocephalia": return .reptile
        case "Amphibia": return .amphibian
        case "Actinopterygii", "Chondrichthyes", "Elasmobranchii", "Holocephali", "Sarcopterygii", "Dipnoi", "Coelacanthi",
             "Myxini", "Petromyzonti", "Cephalaspidomorphi": return .fish
        case "Insecta": return .insect
        default: break
        }
        switch lineage[3] {
        case "Squamata", "Testudines", "Crocodylia": return .reptile
        case "Odonata", "Lepidoptera": return .insect
        default: return nil
        }
    }
}
