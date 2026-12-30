import AppKit
import AbacusSupport

/// The menu bar, built in code.
@MainActor
enum MainMenu {
    static func build(app: AbacusTool, main: MainWindowController) -> NSMenu {
        let bar = NSMenu()
        bar.addItem(submenu(applicationMenu(app: app)))
        bar.addItem(submenu(fileMenu(main: main)))
        bar.addItem(submenu(editMenu(main: main)))
        bar.addItem(submenu(viewMenu(app: app, main: main)))
        let window = windowMenu(app: app)
        bar.addItem(submenu(window))
        let help = helpMenu(main: main)
        bar.addItem(submenu(help))
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return bar
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, key: String = "",
                            modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.target = target
        item.tag = tag
        menu.addItem(item)
        return item
    }

    private static func applicationMenu(app: AbacusTool) -> NSMenu {
        let menu = NSMenu(title: "Abacus")
        add(menu, "Settings…", #selector(AbacusTool.showSettings(_:)), key: ",", target: app)
        add(menu, "Update Currency Rates", #selector(AbacusTool.updateRates(_:)), target: app)
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = add(menu, "Services", nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        add(menu, "Hide Mantel", #selector(NSApplication.hide(_:)), key: "h")
        add(menu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option])
        add(menu, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        menu.addItem(.separator())
        add(menu, "Quit Mantel", #selector(NSApplication.terminate(_:)), key: "q")
        return menu
    }

    private static func fileMenu(main: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "File")
        add(menu, "New Note", #selector(MainWindowController.newNote(_:)), key: "n", target: main)
        menu.addItem(.separator())
        add(menu, "Import…", #selector(MainWindowController.importNotes(_:)), key: "o", target: main)
        add(menu, "Export…", #selector(MainWindowController.exportNote(_:)), key: "s", target: main)
        add(menu, "Print…", #selector(MainWindowController.printNote(_:)), key: "p", target: main)
        menu.addItem(.separator())
        add(menu, "Delete Note", #selector(MainWindowController.deleteNote(_:)), key: "\u{8}", target: main)
        menu.addItem(.separator())
        add(menu, "Close", #selector(NSWindow.performClose(_:)), key: "w")
        return menu
    }

    private static func editMenu(main: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Edit")
        add(menu, "Undo", Selector(("undo:")), key: "z")
        add(menu, "Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift])
        menu.addItem(.separator())
        add(menu, "Cut", #selector(NSText.cut(_:)), key: "x")
        add(menu, "Copy", #selector(NSText.copy(_:)), key: "c")
        add(menu, "Paste", #selector(NSText.paste(_:)), key: "v")
        add(menu, "Select All", #selector(NSText.selectAll(_:)), key: "a")
        menu.addItem(.separator())
        add(menu, "Copy Answer", #selector(MainWindowController.copyAnswer(_:)), key: "c", modifiers: [.command, .shift], target: main)
        add(menu, "Copy Line with Answer", #selector(MainWindowController.copyLineWithAnswer(_:)), key: "c", modifiers: [.command, .control], target: main)
        add(menu, "Copy All", #selector(MainWindowController.copyAll(_:)), key: "c", modifiers: [.command, .option], target: main)
        let copyAs = NSMenu(title: "Copy All As")
        for style in NoteCopyStyle.allCases {
            add(copyAs, style.displayName, #selector(MainWindowController.copyNote(_:)), target: main).representedObject = style.rawValue
        }
        add(menu, "Copy All As", nil).submenu = copyAs
        menu.addItem(.separator())
        add(menu, "Surround with Parentheses", #selector(MainWindowController.surroundWithParentheses(_:)), key: "0", modifiers: [.command, .shift], target: main)
        menu.addItem(.separator())

        let find = NSMenu(title: "Find")
        let finder = #selector(NSTextView.performTextFinderAction(_:))
        add(find, "Find…", finder, key: "f", tag: NSTextFinder.Action.showFindInterface.rawValue)
        add(find, "Find and Replace…", finder, key: "f", modifiers: [.command, .option], tag: NSTextFinder.Action.showReplaceInterface.rawValue)
        add(find, "Find Next", finder, key: "g", tag: NSTextFinder.Action.nextMatch.rawValue)
        add(find, "Find Previous", finder, key: "g", modifiers: [.command, .shift], tag: NSTextFinder.Action.previousMatch.rawValue)
        add(find, "Use Selection for Find", finder, key: "e", tag: NSTextFinder.Action.setSearchString.rawValue)
        add(menu, "Find", nil).submenu = find
        return menu
    }

    private static func viewMenu(app: AbacusTool, main: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "View")
        add(menu, "Show Sidebar", #selector(MainWindowController.toggleSidebar(_:)), key: "s", modifiers: [.command, .control], target: main)
        add(menu, "Always on Top", #selector(MainWindowController.toggleAlwaysOnTop(_:)), target: main)
        menu.addItem(.separator())
        add(menu, "Bigger", #selector(MainWindowController.biggerText(_:)), key: "+", target: main)
        // ⌘= is the same key without Shift; accept it too, without listing it twice.
        let plain = add(menu, "Bigger", #selector(MainWindowController.biggerText(_:)), key: "=", target: main)
        plain.isHidden = true
        plain.allowsKeyEquivalentWhenHidden = true
        add(menu, "Smaller", #selector(MainWindowController.smallerText(_:)), key: "-", target: main)
        menu.addItem(.separator())

        let theme = NSMenu(title: "Theme")
        for mode in ThemeMode.allCases {
            add(theme, mode.title, #selector(AbacusTool.chooseTheme(_:)), target: app).representedObject = mode.rawValue
        }
        add(menu, "Theme", nil).submenu = theme
        return menu
    }

    private static func windowMenu(app: AbacusTool) -> NSMenu {
        let menu = NSMenu(title: "Window")
        add(menu, "Minimise", #selector(NSWindow.performMiniaturize(_:)), key: "m")
        add(menu, "Zoom", #selector(NSWindow.performZoom(_:)))
        menu.addItem(.separator())
        add(menu, "Quick Sum", #selector(AbacusTool.showQuickCalculation(_:)), target: app)
        menu.addItem(.separator())
        add(menu, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        return menu
    }

    private static func helpMenu(main: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Help")
        add(menu, "Syntax Guide", #selector(MainWindowController.showSyntaxGuide(_:)), target: main)
        return menu
    }
}
