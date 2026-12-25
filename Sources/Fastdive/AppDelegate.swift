import AppKit
import FastdiveKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let dive = Dive()
    private var stage: Stage!
    private var status: NSStatusItem!
    private lazy var setup = Setup(dive)
    private var setupWindow: NSWindow?
    private lazy var phone = Phone(dive)
    private var phoneWindow: NSWindow?
    private lazy var typed = Typed()
    private var typedWindow: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        // A rebuilt app is a new binary to macOS. Clear what older builds were given, so the
        // person only has to grant the permissions again instead of removing stale ones first.
        Grants.sweepOldBuilds()
        stage = Stage(dive)
        dive.onSetup = { [unowned self] in showSetup() }

        // A new icon starts at the far left, where a full menu bar hides it. This one starts near the clock.
        UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position Fastdive": 260])
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "Fastdive"
        let glyph = Bundle.main.image(forResource: "MenuBar")
        glyph?.isTemplate = true
        glyph?.size = NSSize(width: 18, height: 18)
        status.button?.image = glyph ?? NSImage(systemSymbolName: "face.smiling", accessibilityDescription: nil)
        status.button?.setAccessibilityLabel("Fastdive")
        status.menu = NSMenu()
        status.menu?.delegate = self

        HotKey.register(down: { [unowned self] in dive.press() }, up: { [unowned self] in dive.release() })
        dive.connect()
        phone.open()
        if !(Rights.hands && Rights.eyes && Voice.allowed) {
            showSetup()
            return
        }
        fetch()
        if !startedAtLogin { dive.listen() }
    }

    /// Gets the natural voice if it is wanted and not here.
    private func fetch() { if dive.aloud { Speaks.own.fetch() } }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        dive.listen()
        return false
    }

    private var startedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: Setup

    private func showSetup() {
        if setupWindow == nil {
            NSApp.mainMenu = editing()
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Fastdive"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let view = NSHostingController(rootView: SetupView(dive: dive, setup: setup) { [unowned self, unowned w] in
                w.close()
                NSApp.hide(nil)
                fetch()
                dive.listen()
            })
            // The window grows and shrinks with the field for a key.
            view.sizingOptions = .preferredContentSize
            w.contentViewController = view
            w.setContentSize(w.contentViewController!.view.fittingSize)
            w.center()
            setupWindow = w
        }
        setup.open()
        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ note: Notification) { if note.object as? NSWindow == setupWindow { setup.close() } }

    /// The helper for calls has to free the line, which takes a moment.
    func applicationWillTerminate(_ note: Notification) { phone.calls.stop() }

    @objc private func openPhone() {
        if phoneWindow == nil {
            if NSApp.mainMenu == nil { NSApp.mainMenu = editing() }
            let view = NSHostingController(rootView: PhoneView(phone: phone, form: PhoneForm()))
            view.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: view)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.title = "Phone Line"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.center()
            phoneWindow = w
        }
        phoneWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Somewhere to type when speaking is not handy, on the same road as a text from a phone line.
    @objc private func openTyped() {
        if typedWindow == nil {
            if NSApp.mainMenu == nil { NSApp.mainMenu = editing() }
            let view = NSHostingController(rootView: TypedView(dive: dive, typed: typed))
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "Type to Fastdive"
            w.isReleasedWhenClosed = false
            w.contentViewController = view
            w.setContentSize(w.contentViewController!.view.fittingSize)
            w.center()
            typedWindow = w
        }
        typedWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func phoneOn() { phone.wanted.toggle() }

    /// This app has no menu bar, but Command-V in a text field works only with such a menu.
    private func editing() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return menu
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = switch dive.link {
        case .ready: !dive.ready ? "Needs your permission" : dive.voice.problem ?? (dive.voice.open ? dive.formal ? "Listening for “Fastdive”" : "Listening" : "Connected to \(dive.brain.name)")
        case .checking, .starting: "Connecting to \(dive.brain.name)…"
        case .missing: dive.brain == .code ? "Claude Code is not installed" : "\(dive.brain.name) needs a key"
        case .signedOut: dive.brain == .code ? "Claude Code is signed out" : "\(dive.brain.name) does not accept the key"
        case .offline: "Claude Code does not start"
        }
        menu.addItem(withTitle: state, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if dive.phase == .working { add(menu, "Stop", #selector(stop)) }
        let ask = add(menu, "Talk to Fastdive", #selector(ask))
        ask.keyEquivalent = "d"
        ask.keyEquivalentModifierMask = [.control, .option]
        let write = add(menu, "Type to Fastdive…", #selector(openTyped))
        write.keyEquivalent = "t"
        write.keyEquivalentModifierMask = [.control, .option]
        add(menu, "Start Over", #selector(forget))
        menu.addItem(.separator())
        add(menu, "Always Listen", #selector(always), on: dive.always)
        if dive.always { add(menu, "Only When I Say “Fastdive”", #selector(formal), on: dive.formal) }
        add(menu, "Speak Its Answers", #selector(aloud), on: dive.aloud)
        menu.addItem(withTitle: "Microphone", action: nil, keyEquivalent: "").submenu = microphones()
        menu.addItem(withTitle: "Thinks With", action: nil, keyEquivalent: "").submenu = brains()
        if phone.ready { add(menu, "Answer My Phone Line", #selector(phoneOn), on: phone.wanted) }
        add(menu, phone.ready ? "Phone Line…" : "Set Up a Phone Line…", #selector(openPhone))
        menu.addItem(.separator())
        add(menu, "Only Show Me How", #selector(showMe), on: dive.show)
        add(menu, "Ask Before Every Action", #selector(careful), on: dive.careful)
        add(menu, "Answer Without Thinking", #selector(noThinking), on: dive.quick)
        add(menu, "Open at Login", #selector(login), on: SMAppService.mainApp.status == .enabled)
        add(menu, "Setup…", #selector(openSetup))
        menu.addItem(.separator())
        add(menu, "About Fastdive", #selector(about))
        menu.addItem(withTitle: "Quit Fastdive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, on: Bool = false) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    private func microphones() -> NSMenu {
        let menu = NSMenu()
        add(menu, "Automatic", #selector(microphone), on: Microphone.chosen == nil)
        menu.addItem(.separator())
        for device in Microphone.all {
            add(menu, device.localizedName, #selector(microphone), on: Microphone.chosen == device.uniqueID).representedObject = device.uniqueID
        }
        return menu
    }

    @objc private func microphone(_ item: NSMenuItem) {
        Microphone.chosen = item.representedObject as? String
        dive.voice.choose()
    }

    private func brains() -> NSMenu {
        let menu = NSMenu()
        for brain in Brain.allCases {
            add(menu, brain.name, #selector(think), on: dive.brain == brain).representedObject = brain
        }
        // The models that the person's own Claude Code offers, so another one is a click away
        // when the one in its settings cannot be reached.
        if dive.brain == .code {
            menu.addItem(.separator())
            let saved = ClaudeCode.savedModel()
            let follow = add(menu, saved.map { "Model: Claude Code setting — \($0)" } ?? "Model: Claude Code default", #selector(chooseModel), on: dive.claudeModelChoice.isEmpty)
            follow.representedObject = ""
            for option in ClaudeCode.models() {
                let item = add(menu, "\(option.label)  ·  \(option.id)", #selector(chooseModel), on: dive.claudeModelChoice == option.id)
                item.representedObject = option.id
            }
        }
        return menu
    }

    @objc private func think(_ item: NSMenuItem) {
        guard let brain = item.representedObject as? Brain else { return }
        setup.think(with: brain)
        if brain.lacksKey { dive.setUp() }
    }

    @objc private func chooseModel(_ item: NSMenuItem) {
        dive.claudeModelChoice = item.representedObject as? String ?? ""
    }

    @objc private func always() { dive.always.toggle() }
    @objc private func formal() { dive.formal.toggle() }
    @objc private func aloud() {
        dive.aloud.toggle()
        fetch()
    }
    @objc private func ask() { dive.listen() }
    @objc private func stop() { dive.stop() }
    @objc private func forget() { dive.forget() }
    @objc private func showMe() { dive.show.toggle() }
    @objc private func careful() { dive.careful.toggle() }
    @objc private func noThinking() { dive.quick.toggle() }
    @objc private func openSetup() { dive.setUp() }

    @objc private func login() {
        let me = SMAppService.mainApp
        try? me.status == .enabled ? me.unregister() : me.register()
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        let line = NSAttributedString(string: "fastdive.velofy.co", attributes: [.link: URL(string: "https://fastdive.velofy.co")!, .font: NSFont.systemFont(ofSize: 11)])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: line])
    }

}
