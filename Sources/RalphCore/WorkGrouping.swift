import Foundation

public extension WorkItem {
    var projectGroupName: String { project.trimmingCharacters(in:.whitespacesAndNewlines) }
    var projectGroupKey: String { workspace.rawValue + ":" + projectGroupName }
}

public struct WorkItemGroup: Identifiable {
    public var id: String
    public var name: String
    public var workspace: Workspace
    public var items: [WorkItem]
    public var title: String { workspace.displayName + " / " + name }
    public static func groups(_ items: [WorkItem]) -> [WorkItemGroup] {
        Dictionary(grouping:items,by:\.projectGroupKey).map { id, items in
            WorkItemGroup(id:id,name:items[0].projectGroupName,workspace:items[0].workspace,items:items)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
