import AppKit

/// Scintora 1.2.1 menu bar structure for HiveDeck:
/// HiveDeck | Swarm | Edit | View | Window
@MainActor
public final class HiveDeckMenuBar: NSObject, NSMenuItemValidation {
    private static var active: HiveDeckMenuBar?
    private weak var vm: SwarmViewModel?
    private var actions: [Int: @MainActor () -> Void] = [:]
    private var nextTag = 1
    private var topBarTag = -1
    private var expandTag = -1

    public static func install(on app: NSApplication, vm: SwarmViewModel) {
        let controller = HiveDeckMenuBar(vm: vm)
        active = controller
        controller.build(on: app, vm: vm)
    }

    private init(vm: SwarmViewModel) {
        self.vm = vm
        super.init()
    }

    @objc private func invokeAction(_ sender: NSMenuItem) {
        actions[sender.tag]?()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let vm else { return true }
        if item.tag == topBarTag {
            item.title = vm.showsTopBar ? "Hide Top Bar" : "Show Top Bar"
            return vm.selectedTab == .fleet
        }
        if item.tag == expandTag {
            item.title = vm.isExpanded ? "Restore Panes" : "Expand Fleet"
            return vm.selectedTab == .fleet
        }
        return true
    }

    private func actionItem(
        _ title: String,
        _ key: String = "",
        _ mods: NSEvent.ModifierFlags = [.command],
        action: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(invokeAction(_:)), keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = mods }
        item.target = self
        item.tag = nextTag
        actions[nextTag] = action
        nextTag += 1
        return item
    }

    private func systemItem(
        _ title: String,
        _ selector: Selector,
        _ key: String = "",
        _ mods: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = mods }
        return item
    }

    private func sep() -> NSMenuItem { .separator() }

    private func build(on app: NSApplication, vm: SwarmViewModel) {
        let bar = NSMenu()

        func addMenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let root = NSMenuItem()
            root.submenu = menu
            bar.addItem(root)
            return menu
        }

        // 1. App menu (Scintora order)
        _ = addMenu("HiveDeck", [
            systemItem("About HiveDeck", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            sep(),
            actionItem("Settings…", ",") { vm.selectedTab = .settings },
            sep(),
            systemItem("Hide HiveDeck", #selector(NSApplication.hide(_:)), "h"),
            systemItem("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            sep(),
            systemItem("Quit HiveDeck", #selector(NSApplication.terminate(_:)), "q"),
        ])

        // 2. Primary domain menu: Swarm (analogous to Scintora's Session menu)
        _ = addMenu("Swarm", [
            actionItem("Pair a Mac…", "n") {
                vm.pairSheetStep = .find
                vm.showPairingSheet = true
            },
            actionItem("Toggle chat drawer", "d") {
                vm.isChatDrawerOpen.toggle()
            },
            actionItem("Pop Out Chat Window", "d", [.command, .shift]) {
                vm.onOpenChatPopout?()
            },
            sep(),
            actionItem("Run Doctor Health Audit", "r") {
                vm.runDoctorAudit()
            },
            sep(),
            systemItem("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])

        // 3. Edit menu (Scintora order)
        _ = addMenu("Edit", [
            systemItem("Undo", Selector(("undo:")), "z"),
            systemItem("Redo", Selector(("redo:")), "z", [.command, .shift]),
            sep(),
            systemItem("Cut", #selector(NSText.cut(_:)), "x"),
            systemItem("Copy", #selector(NSText.copy(_:)), "c"),
            systemItem("Paste", #selector(NSText.paste(_:)), "v"),
            systemItem("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])

        // 4. View menu (Scintora order: Hide/Show Top Bar, Expand Fleet / Restore Panes, tabs, Full Screen)
        let toggleTopBarItem = actionItem("Hide Top Bar", "t", [.command, .option]) {
            vm.toggleTopBar()
        }
        topBarTag = toggleTopBarItem.tag

        let toggleExpandItem = actionItem("Expand Fleet", "e", [.command, .shift]) {
            vm.toggleExpand()
        }
        expandTag = toggleExpandItem.tag

        var viewItems: [NSMenuItem] = [
            toggleTopBarItem,
            toggleExpandItem,
            sep(),
        ]
        for (idx, tab) in HiveDeckTab.allCases.enumerated() {
            viewItems.append(actionItem(tab.chromeTitle, "\(idx + 1)") {
                vm.selectedTab = tab
            })
        }
        viewItems.append(sep())
        viewItems.append(systemItem("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        _ = addMenu("View", viewItems)

        // 5. Window menu (Scintora order)
        let windowsMenu = addMenu("Window", [
            systemItem("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            systemItem("Zoom", #selector(NSWindow.performZoom(_:))),
        ])

        app.mainMenu = bar
        app.windowsMenu = windowsMenu
    }
}
