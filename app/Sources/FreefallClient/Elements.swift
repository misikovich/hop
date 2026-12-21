import AppKit
import FreefallCore

/// Reads the target app's element table (`ax.elements`) with the same walk
/// `ax.query` uses (`AXSearch`), and re-reads one element before acting.
///
/// Privacy: only the app the capture is bound to (pid plus start time) is
/// read, never another app; password fields and what is under them are never
/// listed; elements whose top-left is not on the frame are skipped.
public enum ElementReader {
    /// Roles the model acts on directly (listed first).
    static let actionable: Set<String> = AXNode.textRoles.union(AXNode.pressRoles).union([
        "AXCell", "AXRow", "AXSlider", "AXIncrementor", "AXColorWell",
    ])

    public static func snapshot(_ n: AXNode) -> ElementSnapshot? {
        let map = n.attrs([
            kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute,
            kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue",
            kAXIdentifierAttribute, kAXEnabledAttribute,
        ])
        guard let role = AXNode.stringValue(map[kAXRoleAttribute]), !role.isEmpty,
              let f = AXNode.rectValue(pos: map[kAXPositionAttribute], size: map[kAXSizeAttribute]) else { return nil }
        let name = [
            AXNode.stringValue(map[kAXTitleAttribute]) ?? "",
            AXNode.stringValue(map[kAXDescriptionAttribute]) ?? "",
            AXNode.stringValue(map["AXPlaceholderValue"]) ?? "",
            AXNode.stringValue(map[kAXIdentifierAttribute]) ?? "",
        ].joined(separator: "\u{1F}")
        let enabled = (map[kAXEnabledAttribute] as? Bool) ?? true
        return ElementSnapshot(role: role, name: name, frame: [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)],
                               enabled: enabled, pid: n.pid)
    }

    /// The numbered table for one frame: actionable and enabled first, at most `limit`.
    /// Reuses the batched attribute snapshot collected by `AXSearch.collectSnapshots`
    /// so no element triggers a duplicate set of Mach IPC reads.
    public static func table(of app: NSRunningApplication?, mapping: Mapping?, limit: Int = ElementOrdering.defaultLimit)
        -> (entries: [ElementEntry<AXNode>], truncated: Bool)
    {
        let (_, found) = AXSearch.collectSnapshots(of: app, mapping: mapping, limit: limit * 3, maxNodes: 4000)
        let entries: [ElementEntry<AXNode>] = found.compactMap { node, info, snap in
            guard let snap else { return nil }
            return ElementEntry(info: info, actionable: actionable.contains(info.role), snapshot: snap, ref: node)
        }
        let (numbered, cut) = ElementOrdering.numbered(entries, limit: limit)
        return (numbered, cut || found.count >= limit * 3)
    }
}
