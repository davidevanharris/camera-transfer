import Foundation

// Best of the day, step 4: choosing the list. Pure and deterministic (unit-tested).
//
// - One pick per burst / similar-shots group comes from the candidates (only the group's best frame, plus
//   frames you already hearted, are candidates).
// - People / not people: a quota ("People in the list": Fewer 30%, Balanced 50%, More 70%). Each side is
//   filled by rank; a side whose remaining photos score below `quotaFloor` (or that runs out) gives its
//   places to the other side, and a note says so. Best Photos (`peopleShareFloor` > 0): the share follows
//   how many of the candidates show people, never below that floor and never above
//   `BestPhotosPeople.maximumShare` (BestPeopleQuality.peopleShare). Scores are ranked within each side
//   (BestOfDay.normaliseByPeers), so the floor judges a people photo against other people photos.
// - Blinks: a people photo where someone who matters has closed eyes is not picked when a look-alike people
//   photo of the same moment has everyone's eyes open.
// - Look-alikes across groups: a hard cap (at most `perSceneCap` picks closer than `sceneDistance` in
//   feature-print distance) and a soft penalty (maximal marginal relevance): each candidate's score minus
//   `redundancyWeight` × its similarity to the most similar pick so far.
// - Spread: a small penalty per pick already close in time, and when one camera has more than its share.
// - Videos: at most `maxVideos`.
// - Species (BestSpeciesVariety.swift): a photo of a species not yet in that day's list gets a bounded bonus
//   (`newSpeciesBonus`) while it passes `quotaFloor`. Candidates without species evidence are unaffected.
// All thresholds are first guesses (heuristics), not learned from data.

/// A person's body found by Vision (human rectangles), frame coordinates, top-left origin.
struct CullBody: Codable, Hashable, Sendable {
    var box: NormRect
    var confidence: Double
}

enum BestPeople {
    /// A face at least this tall (fraction of the frame height) is a clear face.
    static let minFaceHeight = 0.04
    /// A body at least this tall and this confident is a person in the picture.
    static let minBodyHeight = 0.2
    static let minBodyConfidence = 0.6
    /// Faces on an animal (cat / dog pose found) must be larger to count, as Vision's face detector
    /// sometimes answers on pets.
    static let minFaceHeightWithAnimal = 0.1

    static func isClearFace(_ face: CullFace) -> Bool {
        face.box.height >= minFaceHeight
    }

    /// People: at least one clear human face or a clearly detected body. Animals and uncertain or tiny
    /// detections are not people. nil analysis: not people.
    static func isPeople(_ analysis: FrameAnalysis?) -> Bool {
        guard let analysis else { return false }
        let faces = analysis.faces ?? []
        let threshold = analysis.subjectMethod == .animalPose ? minFaceHeightWithAnimal : minFaceHeight
        if faces.contains(where: { $0.box.height >= threshold }) { return true }
        let bodies = analysis.humanBodies ?? []
        return bodies.contains { $0.box.height >= minBodyHeight && $0.confidence >= minBodyConfidence }
    }
}

/// The chosen list and what could not be done.
struct BestSelection: Sendable {
    /// Already-pinned photos first, then the picks in rank order.
    var picks: [BestScored] = []
    /// Plain sentences for the list header ("Only 31 people photos scored well enough; ...").
    var notes: [String] = []
    /// Candidates held back because they look like a pick (best first), by the pick they look like.
    var heldBack: [CullContentID: [CullContentID]] = [:]
    var peopleTarget = 0
    var peoplePicked = 0
    var othersPicked = 0
    var videosPicked = 0
}

enum BestSelector {
    static func select(_ scored: [BestScored], settings: BestOfDaySettings, calendar: Calendar = .current) -> BestSelection {
        let order: (BestScored, BestScored) -> Bool = { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.id < rhs.id
        }
        let pinned = scored.filter(\.pinned).sorted(by: order)
        let pool = scored.filter { !$0.pinned }.sorted(by: order)
        let count = pool.count
        let length = max(0, settings.listLength)
        var result = BestSelection()
        result.picks = pinned

        let photos = pool.filter { $0.candidate.kind == .photo }
        let peopleShare = BestPeopleQuality.peopleShare(setting: settings.peopleBalance.share, minimum: settings.peopleShareFloor,
                                                        maximum: BestPhotosPeople.maximumShare,
                                                        peopleCandidates: photos.filter(\.candidate.isPeople).count,
                                                        total: photos.count)
        var targetPeople = Int((Double(length) * peopleShare).rounded())
        var targetOthers = length - targetPeople
        result.peopleTarget = targetPeople
        let maxVideos = settings.maxVideos
        let cap = max(1, settings.perSceneCap)
        let window = BestOfDay.spreadWindow(scored.compactMap(\.candidate.time), listLength: length)
        // Similarity 1 at distance 0, falling to 0 at 1.5 × the scene distance.
        let redundancyScale = max(0.05, settings.sceneDistance * 1.5)
        // Prefix balance: a side may run ahead of its share by this many places.
        // (Tighter when Best Photos asks for a people share, so the share holds in the part that is shown.)
        let slack = Double(settings.peopleShareFloor > 0 ? 2 : max(2, length / 20))

        var cameraTotals: [String: Int] = [:]
        for entry in pool { if let camera = entry.candidate.camera { cameraTotals[camera, default: 0] += 1 } }
        let camerasWithPhotos = cameraTotals.values.reduce(0, +)
        var cameraPicked: [String: Int] = [:]

        // Same moment, someone blinked: a people photo where an important face has closed eyes is not
        // suggested when a look-alike people photo (closer than the scene distance) has everyone's eyes open.
        let openEyes = (pinned + pool).filter { entry in
            let facts = entry.candidate.assessment.facts
            return entry.candidate.isPeople && !facts.blink && facts.eyesOpen == true && entry.candidate.featurePrint != nil
        }
        var yieldsToOpenEyes = [Bool](repeating: false, count: count)
        for index in 0..<count where pool[index].candidate.isPeople && pool[index].candidate.assessment.facts.blink {
            guard let a = pool[index].candidate.featurePrint else { continue }
            yieldsToOpenEyes[index] = openEyes.contains { other in
                guard let b = other.candidate.featurePrint, let distance = FeaturePrintMath.distance(a, b) else { return false }
                return distance < settings.sceneDistance
            }
        }

        var taken = [Bool](repeating: false, count: count)
        var similarity = [Double](repeating: 0, count: count)
        var sameScene = [Int](repeating: 0, count: count)
        var nearInTime = [Int](repeating: 0, count: count)
        var nearestPick = [CullContentID?](repeating: nil, count: count)
        var nearestDistance = [Double](repeating: .infinity, count: count)

        func absorb(_ pick: BestScored) {
            for index in 0..<count where !taken[index] {
                let candidate = pool[index].candidate
                if let a = pick.candidate.featurePrint, let b = candidate.featurePrint,
                   let distance = FeaturePrintMath.distance(a, b) {
                    if distance < settings.sceneDistance { sameScene[index] += 1 }
                    similarity[index] = max(similarity[index], max(0, 1 - distance / redundancyScale))
                    if distance < nearestDistance[index] {
                        nearestDistance[index] = distance
                        nearestPick[index] = pick.id
                    }
                }
                if let t = candidate.time, let u = pick.candidate.time, abs(t.timeIntervalSince(u)) < window {
                    nearInTime[index] += 1
                }
            }
        }
        // Species already in the list, per day (favorites count).
        var coveredSpecies = Set(pinned.compactMap { BestSpeciesVariety.dayKey($0.candidate, calendar: calendar) })
        for entry in pinned { absorb(entry) }

        var picked = 0
        var people = 0
        var others = 0
        var videos = 0
        var peopleShort = false
        var othersShort = false

        func adjusted(_ index: Int) -> Double {
            let candidate = pool[index].candidate
            var value = pool[index].score
            value -= settings.redundancyWeight * similarity[index]
            value -= settings.spreadPenalty * Double(nearInTime[index])
            if cameraTotals.count >= 2, picked >= 4, let camera = candidate.camera, camerasWithPhotos > 0 {
                let expected = Double(cameraTotals[camera] ?? 0) / Double(camerasWithPhotos)
                let current = Double(cameraPicked[camera] ?? 0) / Double(picked)
                value -= settings.cameraSpreadWeight * max(0, current - expected)
            }
            if candidate.species != nil {
                value += BestSpeciesVariety.bonus(pool[index], covered: coveredSpecies, settings: settings, calendar: calendar)
            }
            return value
        }

        while picked < length {
            var bestPeople: (index: Int, value: Double)?
            var bestOthers: (index: Int, value: Double)?
            for index in 0..<count where !taken[index] {
                let candidate = pool[index].candidate
                if sameScene[index] >= cap { continue }
                if yieldsToOpenEyes[index] { continue }
                if candidate.kind == .video && videos >= maxVideos { continue }
                let value = adjusted(index)
                if candidate.isPeople {
                    if bestPeople == nil || value > bestPeople!.value { bestPeople = (index, value) }
                } else {
                    if bestOthers == nil || value > bestOthers!.value { bestOthers = (index, value) }
                }
            }
            var choice: Int?
            switch (bestPeople, bestOthers) {
            case (nil, nil):
                break
            case (let p?, nil):
                if !peopleShort && targetOthers > others { othersShort = true }
                choice = p.index
            case (nil, let o?):
                if !othersShort && targetPeople > people { peopleShort = true }
                choice = o.index
            case (let p?, let o?):
                let peopleFull = people >= targetPeople
                let othersFull = others >= targetOthers
                if peopleFull && !othersFull {
                    if pool[o.index].floorScore < settings.quotaFloor {
                        othersShort = true
                        targetOthers = others
                        targetPeople = length - others
                        choice = p.index
                    } else {
                        choice = o.index
                    }
                } else if othersFull && !peopleFull {
                    if pool[p.index].floorScore < settings.quotaFloor {
                        peopleShort = true
                        targetPeople = people
                        targetOthers = length - people
                        choice = o.index
                    } else {
                        choice = p.index
                    }
                } else {
                    // Both under target (or both full): the better one, unless that side would run
                    // too far ahead of its share of the list so far.
                    let preferPeople = p.value != o.value ? p.value > o.value : pool[p.index].id < pool[o.index].id
                    let share = length > 0 ? Double(targetPeople) / Double(length) : 0.5
                    let next = Double(picked + 1)
                    if preferPeople {
                        let ahead = Double(people + 1) > share * next + slack
                        choice = ahead && pool[o.index].floorScore >= settings.quotaFloor ? o.index : p.index
                    } else {
                        let ahead = Double(others + 1) > (1 - share) * next + slack
                        choice = ahead && pool[p.index].floorScore >= settings.quotaFloor ? p.index : o.index
                    }
                }
            }
            guard let index = choice else { break }
            taken[index] = true
            let pick = pool[index]
            result.picks.append(pick)
            picked += 1
            if pick.candidate.isPeople { people += 1 } else { others += 1 }
            if pick.candidate.kind == .video { videos += 1 }
            if let camera = pick.candidate.camera { cameraPicked[camera, default: 0] += 1 }
            if let key = BestSpeciesVariety.dayKey(pick.candidate, calendar: calendar) { coveredSpecies.insert(key) }
            absorb(pick)
        }

        // Look-alikes held back, under the pick they resemble most.
        var held: [CullContentID: [CullContentID]] = [:]
        for index in 0..<count where !taken[index] {
            if nearestDistance[index] < settings.sceneDistance, let pick = nearestPick[index] {
                held[pick, default: []].append(pool[index].id)
            }
        }
        result.heldBack = held
        result.peoplePicked = people
        result.othersPicked = others
        result.videosPicked = videos

        if picked > 0 {
            let wantedPeople = result.peopleTarget
            let wantedOthers = length - wantedPeople
            if peopleShort || (people < wantedPeople && picked == length) {
                if people < wantedPeople {
                    result.notes.append(people == 0
                        ? "No people photos scored well enough; the list is scenery and wildlife."
                        : "Only \(people) people \(people == 1 ? "photo" : "photos") scored well enough; the rest are scenery and wildlife.")
                }
            } else if othersShort || (others < wantedOthers && picked == length) {
                if others < wantedOthers {
                    result.notes.append(others == 0
                        ? "No photos without people scored well enough; the list is all people."
                        : "Only \(others) \(others == 1 ? "photo" : "photos") without people scored well enough; the rest show people.")
                }
            }
            let lookalikes = (0..<count).filter { !taken[$0] && sameScene[$0] >= cap }.count
            if picked < length && lookalikes > 0 {
                result.notes.append("\(picked) of \(length) places filled: \(lookalikes) more look too much like photos already in the list.")
            }
        }
        return result
    }
}
