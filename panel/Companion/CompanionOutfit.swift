import Foundation

// Seasonal costumes for Stacky. The saved character is never rewritten; the
// view asks here each refresh.
struct SeasonalCostume {
    let skinID: String
    let label: String
    // Inclusive month and day bounds, within one calendar year.
    let from: (month: Int, day: Int)
    let to: (month: Int, day: Int)

    func isInSeason(on date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        let today = (parts.month ?? 0, parts.day ?? 0)
        return today >= from && today <= to
    }

    // Adding a season is one entry here and its art under assets/skins;
    // CompanionSkins.all registers the skin from this list.
    static let all = [
        SeasonalCostume(skinID: StackySkin.christmasID, label: "Christmas", from: (12, 1), to: (12, 31)),
    ]
}

// What Stacky wears: whatever is in season, nothing, or one costume any time.
enum CompanionOutfit: Equatable {
    case auto, off, wear(String)

    static let configKey = "STACKNUDGE_COMPANION_OUTFIT"

    static var all: [CompanionOutfit] { [.auto, .off] + SeasonalCostume.all.map { .wear($0.skinID) } }

    // An unknown value, as a newer build might write, reads as automatic.
    init(config: String?) {
        switch config {
        case "off": self = .off
        case let id? where SeasonalCostume.all.contains { $0.skinID == id }: self = .wear(id)
        default: self = .auto
        }
    }

    var rawValue: String {
        switch self {
        case .auto:        return "auto"
        case .off:         return "off"
        case .wear(let id): return id
        }
    }

    var label: String {
        switch self {
        case .auto:        return "By date"
        case .off:         return "Off"
        case .wear(let id): return SeasonalCostume.all.first { $0.skinID == id }?.label ?? id
        }
    }

    // Only plain Stacky is dressed up; any other character is returned as is.
    static func skinID(for chosen: String, outfit: CompanionOutfit, on date: Date,
                       calendar: Calendar = .current) -> String {
        guard chosen == StackySkin.plainID else { return chosen }
        switch outfit {
        case .off:         return chosen
        case .wear(let id): return id
        case .auto:
            return SeasonalCostume.all.first { $0.isInSeason(on: date, calendar: calendar) }?.skinID ?? chosen
        }
    }
}
