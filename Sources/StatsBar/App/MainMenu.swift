import AppKit

/// The app is a menu bar accessory (LSUIElement) and used to have no main
/// menu at all. Text fields get their ⌘C/⌘V/⌘X/⌘A/⌘Z key equivalents from
/// the main menu's edit items (delivered through the responder chain), so
/// without one every editing shortcut was silently dropped. The menu stays
/// installed while the app is back in `.accessory`: key equivalents still
/// need it even though the menu bar itself is hidden.
enum MainMenu {
    private static let applicationName = "StatsBar"

    static func install() {
        let mainMenu = NSMenu()
        mainMenu.addItem(applicationMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(windowMenuItem())
        NSApplication.shared.mainMenu = mainMenu
    }

    private static func applicationMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: applicationName)
        menu.addItem(
            NSMenuItem(
                title: "关于 \(applicationName)",
                action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                keyEquivalent: ""
            )
        )
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "隐藏 \(applicationName)",
                action: #selector(NSApplication.hide(_:)),
                keyEquivalent: "h"
            )
        )
        let hideOthers = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(
            NSMenuItem(
                title: "全部显示",
                action: #selector(NSApplication.unhideAllApplications(_:)),
                keyEquivalent: ""
            )
        )
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "退出 \(applicationName)",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    /// Standard edit items; targets stay `nil` so the actions travel the
    /// responder chain to the focused field editor.
    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "编辑")
        menu.addItem(
            NSMenuItem(
                title: "撤销",
                action: Selector(("undo:")),
                keyEquivalent: "z"
            )
        )
        let redo = NSMenuItem(
            title: "重做",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "剪切",
                action: #selector(NSText.cut(_:)),
                keyEquivalent: "x"
            )
        )
        menu.addItem(
            NSMenuItem(
                title: "拷贝",
                action: #selector(NSText.copy(_:)),
                keyEquivalent: "c"
            )
        )
        menu.addItem(
            NSMenuItem(
                title: "粘贴",
                action: #selector(NSText.paste(_:)),
                keyEquivalent: "v"
            )
        )
        menu.addItem(
            NSMenuItem(
                title: "全选",
                action: #selector(NSText.selectAll(_:)),
                keyEquivalent: "a"
            )
        )

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static func windowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "窗口")
        menu.addItem(
            NSMenuItem(
                title: "最小化",
                action: #selector(NSWindow.performMiniaturize(_:)),
                keyEquivalent: "m"
            )
        )
        menu.addItem(
            NSMenuItem(
                title: "缩放",
                action: #selector(NSWindow.performZoom(_:)),
                keyEquivalent: ""
            )
        )
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "关闭窗口",
                action: #selector(NSWindow.performClose(_:)),
                keyEquivalent: "w"
            )
        )

        let item = NSMenuItem()
        item.submenu = menu
        NSApplication.shared.windowsMenu = menu
        return item
    }
}
