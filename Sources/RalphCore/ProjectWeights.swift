import Foundation

public enum ProjectWeights {
    public static let linear = "linear", personal = "personal"
    public static let defaults = [linear:10,personal:7]
    public static let rows: [(key:String,name:String)] = [(linear,"Linear"), (personal,"Local tasks")]
    public static func rows(for items:[WorkItem]) -> [(key:String,name:String)] {
        let names = Set(items.filter { $0.workspace == .linear && $0.isMyWork }.map(\.projectGroupName))
        return rows + names.sorted().map { ("project:" + $0, $0) }
    }
    /// Urgent or overdue work only interrupts the queue in projects weighted at least this much.
    public static let interruptAt = 7
    public static let pointsPerStep = 30
}

public extension Preferences {
    func weight(for item: WorkItem) -> Int {
        if item.workspace == .linear, let weight = projectWeights["project:" + item.projectGroupName] {
            return max(1,min(10,weight))
        }
        let key = item.workspace == .linear ? ProjectWeights.linear : ProjectWeights.personal
        return max(1, min(10, projectWeights[key] ?? ProjectWeights.defaults[key] ?? 5))
    }
    /// Urgent/overdue that is actionable by the user and in a project that matters enough to interrupt.
    func canInterrupt(_ item: WorkItem) -> Bool { weight(for: item) >= ProjectWeights.interruptAt }
}
