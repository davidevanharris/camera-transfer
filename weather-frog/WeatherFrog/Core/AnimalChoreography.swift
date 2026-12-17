import Foundation

/// How an animal travels across the scene.
enum MoveStyle: String, CaseIterable {
    case hop, walk, run, climb, fly, slither

    init(text: String) {
        self = MoveStyle(rawValue: text) ?? .walk
    }

    /// Seconds a natural move takes (runners are quickest, climbers slowest).
    var naturalDuration: Double {
        switch self {
        case .hop: return 3.5
        case .walk: return 4.5
        case .run: return 2.5
        case .climb: return 7
        case .fly: return 3.5
        case .slither: return 5
        }
    }

    /// Scene widths per second when sent to a spot.
    var speed: Double {
        switch self {
        case .hop: return 0.12
        case .walk: return 0.10
        case .run: return 0.22
        case .climb: return 0.06
        case .fly: return 0.18
        case .slither: return 0.09
        }
    }
}

/// "Send the animals to a spot": which spot, where it is, and when (in scene seconds).
struct SceneCommand: Equatable {
    var spot: Int
    var x: Double
    var issuedAt: Double
}

/// What an animal is doing at one moment.
struct ChoreoState: Equatable {
    /// 0 (left edge) to 1 (right edge): the centre of the animal.
    var x: Double
    /// How far above the ground, as a share of the animal's own height.
    var lift: Double
    /// Atlas cell 0 to 9.
    var cell: Int
    /// Facing left (movement pictures face right).
    var mirrored: Bool
    /// 0 to 1 while the little accessory falls off, nil otherwise.
    var accessoryDrop: Double?
    /// Resting, so the gentle breathing can play on top.
    var resting: Bool
}

/// One animal's place in today's scene, and the group it moves with.
struct SceneMember: Equatable {
    var id: String
    var move: MoveStyle
    /// The animal whose loop the group follows (itself for a leader or a loner).
    var leaderID: String
    var leaderMove: MoveStyle
    /// 0 for the leader, 1, 2 ... for those following.
    var index: Int
    var groupSize: Int
    /// Where the group starts, 0 to 1.
    var homeX: Double
    /// The leader stays between these, so the whole group fits in the scene.
    var low: Double
    var high: Double
    /// Gap between neighbours in a group, as a share of the scene width.
    var spacing: Double
    /// 0 = far back, 1 = right in front.
    var depth: Double
    /// Size of the drawing at a 430-point-wide scene.
    var size: Double
}

/// The behaviour loop of SPEC.md as a pure function of time: no timers, so it is easy to test and to draw.
/// Every time here is in scene seconds, already multiplied by the speed setting.
enum AnimalChoreography {
    /// Each animal's loop is cut into episodes this long: rest, one activity, rest.
    static let episodeLength: Double = 18
    /// Followers trail the leader by this much, per place in the line.
    static let followDelay: Double = 0.5
    /// How long the little accessory takes to fall and fade.
    static let dropTime: Double = 1.0
    static let eatTime: Double = 4
    static let specialTime: Double = 4
    static let sleepTime: Double = 10
    static let happyHopTime: Double = 0.6

    enum Activity: Equatable {
        case move(to: Double)
        case eat
        case special
        case sleep
    }

    struct Episode: Equatable {
        var start: Double
        var activity: Activity
        var duration: Double
        var end: Double { start + duration }
    }

    /// Whether the scene should stand still.
    static func isFrozen(speed: Double, calm: Bool, reduceMotion: Bool) -> Bool {
        calm || reduceMotion || speed <= 0
    }

    // MARK: Building today's members

    /// Groups the animals (same kind together; each "Wildcard" is its own group), and gives each group a depth, size and lane.
    static func members(for animals: [Animal]) -> [SceneMember] {
        var groups: [[Animal]] = []
        for animal in animals {
            let key = groupKey(animal)
            if let index = groups.firstIndex(where: { groupKey($0[0]) == key }) {
                groups[index].append(animal)
            } else {
                groups.append([animal])
            }
        }
        let depths: [Double]
        switch groups.count {
        case 0, 1: depths = [1]
        case 2: depths = [1, 0.5]
        default: depths = [1, 0.62, 0.3]
        }
        var result: [SceneMember] = []
        for (g, group) in groups.enumerated() {
            let depth = depths[min(g, depths.count - 1)]
            let shrink: Double = group.count == 1 ? 1 : (group.count == 2 ? 0.85 : 0.75)
            let size = (70 + 80 * depth) * shrink
            let share = size / 430
            let spacing = share * 0.85
            let margin = share * 0.5 + 0.02
            let low = margin
            let high = max(low, 1 - margin - spacing * Double(group.count - 1))
            let homeX = low + (high - low) * (Double(g) + 0.5) / Double(groups.count)
            let leader = group[0]
            for (i, animal) in group.enumerated() {
                result.append(SceneMember(id: animal.id, move: animal.moveStyle, leaderID: leader.id, leaderMove: leader.moveStyle,
                                          index: i, groupSize: group.count, homeX: homeX, low: low, high: high,
                                          spacing: spacing, depth: depth, size: size))
            }
        }
        return result
    }

    static func groupKey(_ animal: Animal) -> String {
        animal.kind == "Wildcard" || animal.kind.isEmpty ? "id:" + animal.id : "kind:" + animal.kind
    }

    // MARK: The loop

    /// A steady number from 0 up to 1 for an id and a salt.
    static func unit(_ id: String, _ salt: Int) -> Double {
        var hash: UInt32 = 2_166_136_261
        for scalar in id.unicodeScalars {
            hash = (hash ^ scalar.value) &* 16_777_619
        }
        var random = DailyScene.Generator(state: hash ^ UInt32(truncatingIfNeeded: salt &* 7919))
        return random.next()
    }

    /// Where an animal's episodes begin, so animals do not all start together.
    static func shift(_ id: String) -> Double {
        unit(id, -1) * episodeLength
    }

    static func episodeIndex(_ id: String, time: Double) -> Int {
        Int(((time - shift(id)) / episodeLength).rounded(.down))
    }

    /// The activity in episode `k` (none before the first episode).
    static func episode(_ k: Int, id: String, move: MoveStyle, mood: FrogMood, low: Double, high: Double) -> Episode? {
        guard k >= 0 else { return nil }
        let rest = 3 + 5 * unit(id, k * 4)
        let start = shift(id) + Double(k) * episodeLength + rest
        if mood == .clearNight && k % 3 == 2 {
            return Episode(start: start, activity: .sleep, duration: sleepTime)
        }
        let pick = unit(id, k * 4 + 1)
        if pick < 0.5 {
            let target = low + (high - low) * unit(id, k * 4 + 2)
            return Episode(start: start, activity: .move(to: target), duration: move.naturalDuration)
        } else if pick < 0.75 {
            return Episode(start: start, activity: .eat, duration: eatTime)
        }
        return Episode(start: start, activity: .special, duration: specialTime)
    }

    /// The leader's x when the group is told to go to a spot.
    static func spotTarget(_ command: SceneCommand, low: Double, high: Double) -> Double {
        min(max(command.x, low), high)
    }

    static func travelTime(from: Double, to: Double, move: MoveStyle) -> Double {
        min(max(abs(to - from) / move.speed, 1.2), 7)
    }

    /// Seconds of the spot's own action after arriving.
    static func spotActionTime(_ spot: Int, mood: FrogMood) -> Double {
        switch spot {
        case 0: return specialTime
        case 1: return eatTime
        case 2: return happyHopTime + specialTime
        default: return mood == .clearNight ? sleepTime : 0
        }
    }

    /// The state of a lone animal or a group leader.
    static func state(id: String, move: MoveStyle, mood: FrogMood, time: Double, command: SceneCommand?,
                      homeX: Double = 0.5, low: Double = 0.1, high: Double = 0.9) -> ChoreoState {
        let t = max(time, 0)
        let hasAccessory = mood.accessory != nil

        if let command = command, t >= command.issuedAt {
            let start = command.issuedAt
            let from = state(id: id, move: move, mood: mood, time: start, command: nil, homeX: homeX, low: low, high: high).x
            let target = spotTarget(command, low: low, high: high)
            let travel = travelTime(from: from, to: target, move: move)
            let arrive = start + travel
            let finish = arrive + spotActionTime(command.spot, mood: mood)
            let drop: Double? = hasAccessory && t - start < dropTime ? (t - start) / dropTime : nil
            if t < arrive {
                return travelling(from: from, to: target, move: move, progress: (t - start) / travel,
                                  local: t - start, duration: travel, drop: drop)
            }
            if t < finish {
                let since = t - arrive
                switch command.spot {
                case 0:
                    return ChoreoState(x: target, lift: 0, cell: 4, mirrored: false, accessoryDrop: drop, resting: false)
                case 1:
                    return ChoreoState(x: target, lift: 0, cell: 3, mirrored: false, accessoryDrop: drop, resting: false)
                case 2:
                    if since < happyHopTime {
                        let lift = 0.18 * sin(Double.pi * since / happyHopTime)
                        return ChoreoState(x: target, lift: lift, cell: 2, mirrored: false, accessoryDrop: drop, resting: false)
                    }
                    return ChoreoState(x: target, lift: 0, cell: 4, mirrored: false, accessoryDrop: drop, resting: false)
                default:
                    return ChoreoState(x: target, lift: 0, cell: 5, mirrored: false, accessoryDrop: drop, resting: false)
                }
            }
            // After the visit the usual loop carries on from the spot.
            return natural(id: id, move: move, mood: mood, time: t, homeX: homeX, low: low, high: high,
                           after: finish, place: target)
        }
        return natural(id: id, move: move, mood: mood, time: t, homeX: homeX, low: low, high: high,
                       after: nil, place: homeX)
    }

    /// The usual loop. With `after` set, activities that start before it are skipped and `place` is where the animal was then.
    static func natural(id: String, move: MoveStyle, mood: FrogMood, time t: Double, homeX: Double,
                        low: Double, high: Double, after: Double?, place: Double) -> ChoreoState {
        let k = episodeIndex(id, time: t)
        let hasAccessory = mood.accessory != nil
        if let current = episode(k, id: id, move: move, mood: mood, low: low, high: high),
           t >= current.start, t < current.end, after == nil || current.start >= (after ?? 0) {
            let local = t - current.start
            let drop: Double? = hasAccessory && local < dropTime ? local / dropTime : nil
            switch current.activity {
            case .move(let target):
                let from = restingPlace(id: id, move: move, mood: mood, time: current.start, before: k,
                                        homeX: homeX, low: low, high: high, after: after, place: place)
                return travelling(from: from, to: target, move: move, progress: local / current.duration,
                                  local: local, duration: current.duration, drop: drop)
            case .eat:
                let x = restingPlace(id: id, move: move, mood: mood, time: t, before: k, homeX: homeX, low: low, high: high, after: after, place: place)
                return ChoreoState(x: x, lift: 0, cell: 3, mirrored: false, accessoryDrop: drop, resting: false)
            case .special:
                let x = restingPlace(id: id, move: move, mood: mood, time: t, before: k, homeX: homeX, low: low, high: high, after: after, place: place)
                return ChoreoState(x: x, lift: 0, cell: 4, mirrored: false, accessoryDrop: drop, resting: false)
            case .sleep:
                let x = restingPlace(id: id, move: move, mood: mood, time: t, before: k, homeX: homeX, low: low, high: high, after: after, place: place)
                return ChoreoState(x: x, lift: 0, cell: 5, mirrored: false, accessoryDrop: drop, resting: false)
            }
        }
        let x = restingPlace(id: id, move: move, mood: mood, time: t, before: k + 1, homeX: homeX, low: low, high: high, after: after, place: place)
        return ChoreoState(x: x, lift: 0, cell: mood.restingCell, mirrored: false, accessoryDrop: nil, resting: true)
    }

    /// Where the animal stands at `time` when it is not travelling: the end of the last finished move
    /// in an episode before `before`, or the starting place.
    static func restingPlace(id: String, move: MoveStyle, mood: FrogMood, time: Double, before: Int,
                             homeX: Double, low: Double, high: Double, after: Double?, place: Double) -> Double {
        var k = before - 1
        let stop = max(0, before - 40)
        while k >= stop {
            if let e = episode(k, id: id, move: move, mood: mood, low: low, high: high) {
                if let after = after, e.start < after {
                    return place
                }
                if case .move(let target) = e.activity, e.end <= time {
                    return target
                }
            }
            k -= 1
        }
        return place
    }

    /// Travelling between two places in the animal's own style.
    static func travelling(from: Double, to: Double, move: MoveStyle, progress: Double, local: Double,
                           duration: Double, drop: Double?) -> ChoreoState {
        let p = min(max(progress, 0), 1)
        // Ease in and out so starts and stops are gentle.
        let eased = p * p * (3 - 2 * p)
        var x = from + (to - from) * eased
        var lift: Double = 0
        switch move {
        case .hop:
            let hops = max(1, (duration * 1.5).rounded())
            lift = 0.10 * abs(sin(Double.pi * hops * p))
        case .walk, .run:
            lift = 0
        case .climb:
            lift = 0.03 * (0.5 + 0.5 * sin(2 * Double.pi * 1.2 * local))
        case .slither:
            x += 0.006 * sin(2 * Double.pi * 1.5 * local)
        case .fly:
            lift = 0.9 * sin(Double.pi * p)
        }
        let frame = Int((local * 3).rounded(.down)) % 2
        return ChoreoState(x: min(max(x, 0), 1), lift: max(lift, 0), cell: frame == 0 ? 1 : 2,
                           mirrored: to < from, accessoryDrop: drop, resting: false)
    }

    // MARK: Groups

    /// A member of today's scene: leaders run their own loop, followers trail the leader and stop beside it.
    static func state(for member: SceneMember, mood: FrogMood, time: Double, command: SceneCommand?) -> ChoreoState {
        let delay = followDelay * Double(member.index)
        var s = state(id: member.leaderID, move: member.leaderMove, mood: mood, time: max(time - delay, 0),
                      command: command, homeX: member.homeX, low: member.low, high: member.high)
        s.x = min(max(s.x + member.spacing * Double(member.index), 0), 1)
        return s
    }

    /// Standing still (calm scene, Reduce Motion): the resting picture, at home or at the spot last chosen.
    static func frozenState(for member: SceneMember, mood: FrogMood, command: SceneCommand?) -> ChoreoState {
        var x = member.homeX
        if let command = command {
            x = spotTarget(command, low: member.low, high: member.high)
        }
        x = min(max(x + member.spacing * Double(member.index), 0), 1)
        return ChoreoState(x: x, lift: 0, cell: mood.restingCell, mirrored: false, accessoryDrop: nil, resting: true)
    }
}
