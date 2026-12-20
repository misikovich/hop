import AVFoundation
import AppKit
import FreefallCore

extension AXNode: ContextNode {}

/// Answers `ax.query`: the actionable elements of the target app (or, only
/// in a session without a target, the frontmost app) with their frames in
/// screenshot pixels. The brain matches spoken targets ("the search field",
/// "the second result") against these before it pays for a grounding model.
public enum AXSearch {
    static let roles: Set<String> = AXNode.textRoles.union(AXNode.pressRoles).union([
        "AXStaticText", "AXCell", "AXRow", "AXImage", "AXLink", "AXDisclosureTriangle",
        "AXSlider", "AXIncrementor", "AXColorWell",
    ])

    private static let baseAttrs: [String] = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXDescriptionAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXChildrenAttribute,
    ]

    private static let detailAttrs: [String] = [
        kAXIdentifierAttribute,
        "AXPlaceholderValue",
        kAXHelpAttribute,
        kAXValueAttribute,
        kAXEnabledAttribute,
    ]

    /// The app AX may read. With a target set, only that target: the process
    /// instance the capture is bound to (pid plus start time) when there is
    /// one, else the target by name, bundle id or pid; nil when it is not
    /// running. Never another app then, not even the frontmost one. Only a
    /// session without a target falls back to the frontmost app.
    public static func app(target: String?, bound: ProcessIdentity? = nil) -> NSRunningApplication? {
        if let t = target {
            if let b = bound {
                guard ProcessIdentity.stillBound(b, current: ProcessIdentity.of(b.pid)) else { return nil }
                return NSRunningApplication(processIdentifier: b.pid)
            }
            return ScreenCapturer.targetProcess(t)
        }
        let own = ProcessInfo.processInfo.processIdentifier
        if let f = Apps.frontmost, f.processIdentifier != own { return f }
        return nil
    }

    /// Password fields (NSSecureTextField reports role AXTextField with
    /// subrole AXSecureTextField) are never listed, so their values never leave.
    public static func isSecure(role: String, subrole: String) -> Bool {
        ElementContext.isSecure(role: role, subrole: subrole)
    }

    /// The role the brain sees. A search field is a text field with subrole
    /// AXSearchField and is reported as AXSearchField: the safety gate lets
    /// Return there search without asking, and never trusts a field's label
    /// for that ("Email address" is a form field).
    public static func reportedRole(role: String, subrole: String) -> String {
        role == "AXTextField" && subrole == "AXSearchField" ? "AXSearchField" : role
    }

    public static func elements(of a: NSRunningApplication?, mapping: Mapping?, limit: Int = 300, maxNodes: Int = 4000) -> (String?, [AXElementInfo]) {
        let (name, found) = collect(of: a, mapping: mapping, limit: limit, maxNodes: maxNodes)
        return (name, found.map(\.1))
    }

    /// The walk behind `elements` and the element table (`ElementReader`):
    /// each listed element with its AX handle.
    static func collect(of a: NSRunningApplication?, mapping: Mapping?, limit: Int, maxNodes: Int) -> (String?, [(AXNode, AXElementInfo)]) {
        let (name, found) = collectSnapshots(of: a, mapping: mapping, limit: limit, maxNodes: maxNodes)
        return (name, found.map { ($0.0, $0.1) })
    }

    /// The walk behind `elements` and the element table (`ElementReader`):
    /// batch-reads AX attributes once per node, enforces an 80 ms per-call IPC
    /// timeout and a 150 ms wall-clock deadline, and includes elements partially
    /// intersecting the viewport.
    static func collectSnapshots(of a: NSRunningApplication?, mapping: Mapping?, limit: Int, maxNodes: Int)
        -> (String?, [(AXNode, AXElementInfo, ElementSnapshot?)])
    {
        guard let a, let m = mapping else { return (nil, []) }
        let pid = a.processIdentifier
        let root = AXNode.application(pid: pid)
        root.setTimeout(0.08)
        let deadline = CFAbsoluteTimeGetCurrent() + 0.15
        let viewport = CGRect(x: m.display.x, y: m.display.y, width: m.display.widthPt, height: m.display.heightPt)
        var out: [(AXNode, AXElementInfo, ElementSnapshot?)] = []
        let windows = root.allWindows
        // Open menus, popovers, sheets and dialogs are walked first, so the
        // node and element caps never cut them for controls behind them.
        // Only this app's tree: the same root, the same secure-field rule.
        let transient = transientRoots(root, windows: windows)
        // Each node with the nearest named ancestor and the dialog text it
        // inherits (ElementContext), for the brain's safety gate, and the
        // open container it sits in (`layer`).
        // The last field is true only for an open container's own entry.
        var stack: [(AXNode, String, String, String?, Bool)] = windows.map { ($0, "", "", nil, false) }
        // An open container starts with the dialog text of the dialog it sits
        // in (a popover in a "Delete account?" dialog window), as it would
        // have had walked from its window: the gate reads it.
        stack += transient.reversed().map { ($0.node, "", ElementContext.inheritedDialogText($0.node), $0.layer, true) }
        var seen = 0
        while let (n, ancestor, dialog, inherited, isRoot) = stack.popLast(),
              seen < maxNodes, out.count < limit, CFAbsoluteTimeGetCurrent() < deadline
        {
            seen += 1
            // An open container is walked once, from its own entry: not again
            // from its window, nor from a dialog window it sits in (a popover
            // or sheet inside a dialog).
            if !isRoot, transient.contains(where: { CFEqual($0.node.element, n.element) }) { continue }
            n.setTimeout(0.08)
            let base = n.attrs(baseAttrs)
            let role = AXNode.stringValue(base[kAXRoleAttribute]) ?? ""
            let subrole = AXNode.stringValue(base[kAXSubroleAttribute]) ?? ""
            if isSecure(role: role, subrole: subrole) { continue }  // and nothing under it
            let layer = ElementContext.layer(role: role, subrole: subrole) ?? inherited
            let title = AXNode.stringValue(base[kAXTitleAttribute]) ?? ""
            let label = AXNode.stringValue(base[kAXDescriptionAttribute]) ?? ""
            if roles.contains(role),
               let f = AXNode.rectValue(pos: base[kAXPositionAttribute], size: base[kAXSizeAttribute]),
               f.width > 1, f.height > 1, f.intersects(viewport)
            {
                let clipped = f.intersection(viewport)
                if !clipped.isNull, clipped.width > 1, clipped.height > 1,
                   let p0 = m.toShot(clipped.minX, clipped.minY),
                   let p1 = m.toShot(min(clipped.maxX, viewport.maxX - 0.5),
                                     min(clipped.maxY, viewport.maxY - 0.5))
                {
                    let detail = n.attrs(detailAttrs)
                    let id = AXNode.stringValue(detail[kAXIdentifierAttribute]) ?? ""
                    let placeholder = AXNode.stringValue(detail["AXPlaceholderValue"]) ?? ""
                    let help = String((AXNode.stringValue(detail[kAXHelpAttribute]) ?? "").prefix(ElementContext.nameLimit))
                    let value = String((AXNode.stringValue(detail[kAXValueAttribute]) ?? "").prefix(120))
                    let enabled = (detail[kAXEnabledAttribute] as? Bool) ?? true
                    let named = !(title.isEmpty && label.isEmpty && id.isEmpty && placeholder.isEmpty && value.isEmpty)
                    if named || ElementContext.listsUnnamed(pressable: AXNode.pressRoles.contains(role), help: help, ancestor: ancestor) {
                        let unnamed = title.isEmpty && label.isEmpty && placeholder.isEmpty && help.isEmpty && id.isEmpty
                        let info = AXElementInfo(role: reportedRole(role: role, subrole: subrole),
                                                 title: title.nilIfEmpty, label: label.nilIfEmpty,
                                                 placeholder: placeholder.nilIfEmpty, id: id.nilIfEmpty,
                                                 value: value.nilIfEmpty,
                                                 x: p0.x, y: p0.y, w: max(1, p1.x - p0.x), h: max(1, p1.y - p0.y),
                                                 help: help.nilIfEmpty, ancestor: unnamed ? ancestor.nilIfEmpty : nil,
                                                 dialog: dialog.nilIfEmpty, layer: layer)
                        let snap = role.isEmpty ? nil : ElementSnapshot(
                            role: role,
                            name: [title, label, placeholder, id].joined(separator: "\u{1F}"),
                            frame: [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)],
                            enabled: enabled,
                            pid: pid
                        )
                        out.append((n, info, snap))
                    }
                }
            }
            // Text fields and buttons rarely hold more actionable children.
            if !AXNode.textRoles.contains(role) {
                let own = title.isEmpty ? label : title
                let childAncestor = ElementContext.ancestor(role: role, ownName: own, inherited: ancestor)
                let childDialog = ElementContext.isDialog(role: role, subrole: subrole, title: own) ? dialogText(n, title: own) : dialog
                let children = (base[kAXChildrenAttribute] as? [AXUIElement])?.map(AXNode.init) ?? []
                stack.append(contentsOf: children.reversed().map { ($0, childAncestor, childDialog, layer, false) })
            }
        }
        return (a.localizedName, out)
    }

    /// The app's open menus, popovers, sheets and dialogs, found cheaply
    /// (a few attribute reads, no tree walk): dialog windows, sheets and
    /// popovers directly in a window, menus and popovers hanging off the
    /// app (context and pop-up menus), the open menu of the menu bar, and
    /// the container the focused element sits in. Closed menus have no
    /// frame and are left out. Never another app: everything comes from `root`.
    static func transientRoots(_ root: AXNode, windows: [AXNode]) -> [(node: AXNode, layer: String)] {
        var out: [(node: AXNode, layer: String)] = []
        func add(_ n: AXNode) {
            guard let layer = ElementContext.layer(role: n.role, subrole: n.subrole) else { return }
            guard let f = n.frame, f.width > 1, f.height > 1 else { return }
            if out.contains(where: { CFEqual($0.node.element, n.element) }) { return }
            out.append((n, layer))
        }
        root.children.forEach(add)  // context and pop-up menus
        for w in windows {
            add(w)  // a dialog or alert window
            w.children.forEach(add)  // its sheet or popover
        }
        // An open menu bar menu hangs off its selected item.
        if let bar = root.node(kAXMenuBarAttribute) {
            for item in bar.children where (item.attr(kAXSelectedAttribute) as? Bool) == true { item.children.forEach(add) }
        }
        // Focus sits in what just opened (a menu item, a popover's field).
        var p = root.focused
        for _ in 0..<16 {
            guard let n = p else { break }
            let role = n.role
            if ElementContext.layer(role: role, subrole: n.subrole) != nil {
                add(n)
                break
            }
            if role == "AXApplication" || role == "AXWindow" { break }
            p = n.parent
        }
        return out
    }

    /// A dialog's title and the text in it (static texts, a bounded walk,
    /// never under a password field), for the gate: "Delete “Report 12”?
    /// This cannot be undone."
    static func dialogText(_ d: AXNode, title: String, maxNodes: Int = 80) -> String {
        ElementContext.dialogText(of: d, title: title, maxNodes: maxNodes)
    }

    /// The focused element of the app AX may read (`app(target:bound:)`):
    /// its role, name (title, description, placeholder, help, else its
    /// nearest named ancestor) and the dialog around it. Never a value.
    /// Call it off the main thread: an app that hangs answers late.
    public static func focus(of a: NSRunningApplication?) -> (role: String, title: String, context: String)? {
        guard let a else { return nil }
        let root = AXNode.application(pid: a.processIdentifier)
        AXUIElementSetMessagingTimeout(root.element, 0.1)
        guard let f = root.focused else { return nil }
        let fmap = f.attrs([kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXHelpAttribute, kAXParentAttribute])
        let fRole = AXNode.stringValue(fmap[kAXRoleAttribute]) ?? ""
        let fSub = AXNode.stringValue(fmap[kAXSubroleAttribute]) ?? ""
        let role = isSecure(role: fRole, subrole: fSub) ? "AXSecureTextField" : reportedRole(role: fRole, subrole: fSub)
        var title = ElementContext.name(
            title: AXNode.stringValue(fmap[kAXTitleAttribute]) ?? "",
            label: AXNode.stringValue(fmap[kAXDescriptionAttribute]) ?? "",
            placeholder: AXNode.stringValue(fmap["AXPlaceholderValue"]) ?? "",
            help: AXNode.stringValue(fmap[kAXHelpAttribute]) ?? ""
        )
        var context = ""
        var p: AXNode? = fmap[kAXParentAttribute].flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? AXNode($0 as! AXUIElement) : nil }
        var depth = 0
        while let n = p, depth < 12 {
            let nmap = n.attrs([kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXParentAttribute])
            let nRole = AXNode.stringValue(nmap[kAXRoleAttribute]) ?? ""
            if nRole == "AXApplication" { break }
            depth += 1
            let nTitle = AXNode.stringValue(nmap[kAXTitleAttribute]) ?? ""
            let nLabel = AXNode.stringValue(nmap[kAXDescriptionAttribute]) ?? ""
            let own = nTitle.isEmpty ? nLabel : nTitle
            if title.isEmpty, nRole != "AXWindow", !own.isEmpty { title = String(own.prefix(ElementContext.nameLimit)) }
            if context.isEmpty, ElementContext.isDialog(role: nRole, subrole: AXNode.stringValue(nmap[kAXSubroleAttribute]) ?? "", title: own) {
                context = dialogText(n, title: own)
            }
            if !title.isEmpty && !context.isEmpty { break }
            p = nmap[kAXParentAttribute].flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? AXNode($0 as! AXUIElement) : nil }
        }
        return (role, title, context)
    }

    /// The app's on-screen window rectangles in frame pixels (the same
    /// rectangles the capture mask keeps), so the brain can check that a
    /// frame shows nothing outside them.
    public static func windowRects(of a: NSRunningApplication?, mapping: Mapping?) -> [[Int]] {
        guard let a, let m = mapping else { return [] }
        return CaptureSource.maskRects(windows: ScreenCapturer.windowBounds(pid: a.processIdentifier), mapping: m)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Plays the live agent's voice (PCM16 24 kHz mono chunks) as it streams in.
public final class VoicePlayer {
    private let playbackLock = NSLock()
    private let audioQueue = DispatchQueue(label: "ai.hop.voice.player", qos: .userInteractive)
    private var pending = 0
    private var generation: UInt64 = 0
    private var configObserver: NSObjectProtocol?
    public var hasPendingAudio: Bool { playbackLock.withLock { pending > 0 } }
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    // Touched only on `audioQueue` so AVAudioEngine / AVAudioPlayerNode calls never hold `playbackLock`.
    var started = false

    public init() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    deinit {
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
    }

    func handleConfigurationChange() {
        bumpGeneration()
        audioQueue.async { [weak self] in
            self?.resetOnQueue()
        }
    }

    @discardableResult
    private func bumpGeneration() -> UInt64 {
        playbackLock.withLock {
            generation &+= 1
            pending = 0
            return generation
        }
    }

    private func resetOnQueue() {
        if started {
            node.stop()
            engine.stop()
            if engine.attachedNodes.contains(node) {
                engine.detach(node)
            }
            started = false
        }
    }

    public func play(_ pcm: Data) {
        let n = pcm.count / 2
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
        buf.frameLength = AVAudioFrameCount(n)
        let dst = buf.floatChannelData![0]
        pcm.withUnsafeBytes { raw in
            for i in 0..<n {
                let lo = Int16(raw[i * 2])
                let hi = Int16(raw[i * 2 + 1]) << 8
                dst[i] = Float(lo | hi) / 32768
            }
        }
        let scheduledGeneration = playbackLock.withLock { () -> UInt64 in
            pending += 1
            return generation
        }
        audioQueue.async { [weak self] in
            guard let self else { return }
            let stillCurrent = self.playbackLock.withLock { self.generation == scheduledGeneration }
            guard stillCurrent else { return }
            if !self.started {
                if !self.engine.attachedNodes.contains(self.node) {
                    self.engine.attach(self.node)
                }
                self.engine.connect(self.node, to: self.engine.mainMixerNode, format: self.format)
                do {
                    try self.engine.start()
                } catch {
                    self.playbackLock.withLock {
                        if self.generation == scheduledGeneration { self.pending = max(0, self.pending - 1) }
                    }
                    return
                }
                self.node.play()
                self.started = true
            }
            self.node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                self.playbackLock.withLock {
                    if self.generation == scheduledGeneration {
                        self.pending = max(0, self.pending - 1)
                    }
                }
            }
        }
    }

    /// Barge-in: drop whatever is still queued.
    public func flush() {
        bumpGeneration()
        audioQueue.async { [weak self] in
            guard let self, self.started else { return }
            self.node.stop()
            self.node.play()
        }
    }

    public func stop() {
        bumpGeneration()
        audioQueue.async { [weak self] in
            self?.resetOnQueue()
        }
    }
}
