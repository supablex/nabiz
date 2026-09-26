import AppKit
import Carbon
import SwiftUI

// MARK: - Global kısayol (Carbon)

final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let id = EventHotKeyID(signature: OSType(0x4E42_5A35), id: 1)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("Nabız: kısayol kaydedilemedi (\(status))") }
    }
}

// MARK: - Panel

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PanelController {
    private let store: Store
    private let ui: UIState
    private var panel: KeyPanel?
    private var monitors: [Any] = []
    private var top = NSPoint.zero
    private var height: CGFloat = 420
    private let width: CGFloat = 340
    var actions: PanelActions!

    init(store: Store, ui: UIState) {
        self.store = store
        self.ui = ui
    }

    var isShown: Bool { panel?.isVisible ?? false }

    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 13
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        let root = PanelView(actions: PanelActions(
            openMain: { [weak self] tab in self?.actions.openMain(tab) },
            openSettings: { [weak self] in self?.actions.openSettings() },
            quit: { [weak self] in self?.actions.quit() },
            onHeight: { [weak self] height in
                DispatchQueue.main.async { self?.resize(height) }
            }))
            .environmentObject(store)
            .environmentObject(ui)
        let hosting = NSHostingView(rootView: root)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
        ])
        panel.contentView = effect
        return panel
    }

    func toggle(from button: NSStatusBarButton?) {
        isShown ? hide() : show(from: button)
    }

    func show(from button: NSStatusBarButton?) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let button, let window = button.window, let screen = window.screen,
           window.occlusionState.contains(.visible), screen.frame.contains(window.frame) {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = screen.visibleFrame
            top = NSPoint(x: min(max(rect.midX - width / 2, visible.minX + 6), visible.maxX - width - 6), y: rect.minY - 5)
        } else {
            // Kalabalık menü çubuğunda simge çentiğin arkasında kalınca sağ üst köşeden aç.
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            let visible = screen.visibleFrame
            top = NSPoint(x: visible.maxX - width - 10, y: visible.maxY - 6)
        }
        panel.setFrame(NSRect(x: top.x, y: top.y - height, width: width, height: height), display: false)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        store.setVisible(true)
        installMonitors()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        store.setVisible(false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func resize(_ newHeight: CGFloat) {
        guard newHeight > 20, abs(newHeight - height) > 0.5 else { return }
        height = ceil(newHeight)
        guard let panel, panel.isVisible else { return }
        panel.setFrame(NSRect(x: top.x, y: top.y - height, width: width, height: height), display: true)
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return event }
                if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape), panel.isKeyWindow {
                    self.hide()
                    return nil
                }
                if event.type == .keyDown, panel.isKeyWindow {
                    let tabs = Tab.allCases
                    let index = tabs.firstIndex(of: self.ui.panelTab) ?? 0
                    if let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1 ... tabs.count).contains(digit) {
                        self.ui.panelTab = tabs[digit - 1]
                        return nil
                    }
                    switch Int(event.keyCode) {
                    case kVK_LeftArrow:
                        self.ui.panelTab = tabs[(index + tabs.count - 1) % tabs.count]
                        return nil
                    case kVK_RightArrow:
                        self.ui.panelTab = tabs[(index + 1) % tabs.count]
                        return nil
                    case kVK_Return:
                        self.actions.openMain(self.ui.panelTab)
                        return nil
                    default:
                        break
                    }
                }
                if event.type == .leftMouseDown, let window = event.window, window !== panel,
                   !String(describing: type(of: window)).contains("StatusBar") {
                    self.hide()
                }
                return event
            }
        }) { monitors.append(local) }
    }
}

// MARK: - Menü çubuğu öğesi

@MainActor
final class StatusController: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: Store
    private let onClick: () -> Void

    init(store: Store, onClick: @escaping () -> Void) {
        self.store = store
        self.onClick = onClick
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.imagePosition = .imageOnly
        refresh()
    }

    @objc private func clicked() { onClick() }

    func refresh() {
        let snap = store.snap
        let defaults = UserDefaults.standard
        var parts: [(symbol: String, text: String, template: String)] = []
        if snap.ready {
            if defaults.bool(forKey: "mb.cpu") { parts.append(("cpu", Fmt.percent(snap.cpu.total), "%100")) }
            if defaults.bool(forKey: "mb.memory") { parts.append(("memorychip", Fmt.percent(snap.memory.usedFraction * 100), "%100")) }
            if defaults.bool(forKey: "mb.gpu") { parts.append(("cube.transparent", Fmt.percent(snap.gpu.util), "%100")) }
            if defaults.bool(forKey: "mb.network") {
                parts.append(("arrow.up.arrow.down", "↓\(Fmt.shortRate(snap.net.inRate)) ↑\(Fmt.shortRate(snap.net.outRate))", "↓99,9M ↑99,9M"))
            }
            if defaults.bool(forKey: "mb.temperature"), let cpu = snap.temps.cpu {
                let value = Pref.tempF ? cpu * 9 / 5 + 32 : cpu
                parts.append(("thermometer.medium", "\(Int(value.rounded()))°", "100°"))
            }
            if defaults.bool(forKey: "mb.battery"), let battery = snap.battery {
                parts.append((battery.charging ? "battery.100percent.bolt" : "battery.75percent", Fmt.percent(battery.percent), "%100"))
            }
        }
        item.button?.image = parts.isEmpty ? Self.icon : Self.render(parts)
        var tip = "Nabız — CPU \(Fmt.percent(snap.cpu.total)) · Bellek \(Fmt.mem(snap.memory.used)) · GPU \(Fmt.percent(snap.gpu.util))"
        if let battery = snap.battery { tip += " · Pil \(Fmt.percent(battery.percent))" }
        item.button?.toolTip = tip + "\n⌥5 ile aç"
    }

    private static let icon: NSImage = {
        let image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Nabız")!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))!
        image.isTemplate = true
        return image
    }()

    /// Simge + değer çiftlerini tek bir şablon görsele çizer; menü çubuğu rengini sistem uygular.
    private static func render(_ parts: [(symbol: String, text: String, template: String)]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let height: CGFloat = 18
        var items: [(NSImage?, NSAttributedString, CGFloat)] = []
        var width: CGFloat = 0
        for part in parts {
            let symbol = NSImage(systemSymbolName: part.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            let text = NSAttributedString(string: part.text, attributes: attributes)
            let textWidth = max(text.size().width, NSAttributedString(string: part.template, attributes: attributes).size().width)
            items.append((symbol, text, textWidth))
            width += (symbol?.size.width ?? 0) + 3 + textWidth
        }
        width += CGFloat(max(parts.count - 1, 0)) * 8
        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (symbol, text, textWidth) in items {
                if let symbol {
                    symbol.draw(in: NSRect(x: x, y: (height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
                    x += symbol.size.width + 3
                }
                let size = text.size()
                text.draw(at: NSPoint(x: x + textWidth - size.width, y: (height - size.height) / 2))
                x += textWidth + 8
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Ana pencere

@MainActor
final class MainWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    private let store: Store
    private let ui: UIState
    private let openSettings: () -> Void
    private var shown = false
    private static let tabsID = NSToolbarItem.Identifier("tabs")
    private static let searchID = NSToolbarItem.Identifier("search")
    private static let settingsID = NSToolbarItem.Identifier("settings")

    init(store: Store, ui: UIState, openSettings: @escaping () -> Void) {
        self.store = store
        self.ui = ui
        self.openSettings = openSettings
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Nabız"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 1000, height: 700)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView().environmentObject(store).environmentObject(ui))
        window.center()
        window.setFrameAutosaveName("NabizMain")
        super.init(window: window)
        window.delegate = self
        let toolbar = NSToolbar(identifier: "NabizToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifiers = [Self.tabsID]
        window.toolbar = toolbar
    }

    required init?(coder: NSCoder) { fatalError() }

    func present(tab: Tab? = nil) {
        if let tab { ui.tab = tab }
        if !shown {
            shown = true
            store.setVisible(true)
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if shown {
            shown = false
            store.setVisible(false)
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.tabsID, .flexibleSpace, Self.searchID, Self.settingsID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.tabsID:
            let item = NSToolbarItem(itemIdentifier: id)
            let hosting = NSHostingView(rootView: TabBar(ui: ui))
            hosting.frame.size = hosting.fittingSize
            item.view = hosting
            item.label = "Sekmeler"
            return item
        case Self.searchID:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = "Uygulama ara"
            item.searchField.delegate = self
            item.preferredWidthForSearchField = 180
            return item
        case Self.settingsID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Ayarlar")
            item.label = "Ayarlar"
            item.toolTip = "Ayarlar"
            item.target = self
            item.action = #selector(settingsClicked)
            item.isBordered = true
            return item
        default:
            return nil
        }
    }

    @objc private func settingsClicked() { openSettings() }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        ui.search = field.stringValue
    }
}

// MARK: - Uygulama

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = Store()
    private let ui = UIState()
    private var status: StatusController!
    private var panel: PanelController!
    private var main: MainWindowController?
    private var settings: NSWindow?
    private var hotKey: HotKey?
    private var appliedAppearance = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        Pref.register()
        buildMenu()
        applyPrefs()
        panel = PanelController(store: store, ui: ui)
        status = StatusController(store: store) { [weak self] in
            guard let self else { return }
            self.panel.toggle(from: self.status.item.button)
        }
        panel.actions = PanelActions(
            openMain: { [weak self] tab in
                self?.panel.hide()
                self?.showMain(tab)
            },
            openSettings: { [weak self] in
                self?.panel.hide()
                self?.showSettings()
            },
            quit: { NSApp.terminate(nil) },
            onHeight: { _ in })
        store.onUpdate = { [weak self] in self?.status.refresh() }
        store.start()
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_5), modifiers: UInt32(optionKey)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.toggle(from: self.status.item.button)
            }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyPrefs()
                self?.status.refresh()
            }
        }
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            showMain(.overview)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain(nil)
        return true
    }

    private func showMain(_ tab: Tab?) {
        if main == nil { main = MainWindowController(store: store, ui: ui) { [weak self] in self?.showSettings() } }
        main?.present(tab: tab)
    }

    @objc private func showSettingsAction() { showSettings() }
    @objc private func showMainAction() { showMain(nil) }

    @objc private func selectTab(_ sender: NSMenuItem) {
        showMain(Tab.allCases[sender.tag])
    }

    private func showSettings() {
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 420), styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "Nabız Ayarları"
            window.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: SettingsView())
            window.contentView = hosting
            window.setContentSize(hosting.fittingSize)
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    private func applyPrefs() {
        let defaults = UserDefaults.standard
        let appearance = defaults.integer(forKey: "appearance")
        if appearance != appliedAppearance {
            appliedAppearance = appearance
            NSApp.appearance = appearance == 1 ? NSAppearance(named: .aqua) : appearance == 2 ? NSAppearance(named: .darkAqua) : nil
        }
        let policy: NSApplication.ActivationPolicy = defaults.bool(forKey: "showInDock") ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            let visible = NSApp.windows.filter { $0.isVisible && !($0 is KeyPanel) }
            NSApp.setActivationPolicy(policy)
            if policy == .accessory {
                DispatchQueue.main.async {
                    NSApp.activate(ignoringOtherApps: true)
                    visible.forEach { $0.makeKeyAndOrderFront(nil) }
                }
            }
        }
    }

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Nabız Hakkında", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: "Ayarlar…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Nabız'ı Gizle", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Nabız'dan Çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Düzen")
        editMenu.addItem(withTitle: "Geri Al", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Kes", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Kopyala", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Yapıştır", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Tümünü Seç", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Görünüm")
        for (index, tab) in Tab.allCases.enumerated() {
            let item = viewMenu.addItem(withTitle: tab.title, action: #selector(selectTab(_:)), keyEquivalent: "\(index + 1)")
            item.tag = index
            item.target = self
        }
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Pencere")
        let open = windowMenu.addItem(withTitle: "Nabız Penceresi", action: #selector(showMainAction), keyEquivalent: "0")
        open.target = self
        windowMenu.addItem(withTitle: "Küçült", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Kapat", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

// MARK: - Giriş noktası

/// `Nabiz --dump`: arayüz olmadan ölçümleri yazdırır (doğrulama için).
func dump() {
    Pref.register()
    let sampler = Sampler()
    let started = Date()
    _ = sampler.sampleNow()
    let first = Date().timeIntervalSince(started)
    Thread.sleep(forTimeInterval: 2)
    let again = Date()
    let s = sampler.sampleNow()
    print(String(format: "Örnek süresi: ilk %.0f ms, sonraki %.0f ms", first * 1000, Date().timeIntervalSince(again) * 1000))
    print("CPU \(Fmt.percent(s.cpu.total)) (kullanıcı \(Fmt.percent(s.cpu.user)), sistem \(Fmt.percent(s.cpu.system))) çekirdek: \(s.cpu.perCore.map { Int($0) })  yük \(s.cpu.load)")
    let m = s.memory
    print("Bellek \(Fmt.mem(m.used))/\(Fmt.mem(m.total)) uyg \(Fmt.mem(m.app)) kablolu \(Fmt.mem(m.wired)) sıkış \(Fmt.mem(m.compressed)) önbellek \(Fmt.mem(m.cached)) takas \(Fmt.mem(m.swapUsed)) baskı \(m.pressure.title)")
    print("GPU \(s.gpu.model) \(s.gpu.cores) çekirdek: \(Fmt.percent(s.gpu.util)) bellek \(Fmt.mem(s.gpu.memoryInUse))")
    print("Disk \(s.disk.name) boş \(Fmt.size(Double(s.disk.free)))/\(Fmt.size(Double(s.disk.total))) okuma \(Fmt.rate(s.disk.readRate)) yazma \(Fmt.rate(s.disk.writeRate))")
    print("Ağ \(s.net.interface) \(s.net.address) ↓\(Fmt.rate(s.net.inRate)) ↑\(Fmt.rate(s.net.outRate)) toplam ↓\(Fmt.size(Double(s.net.inTotal))) ↑\(Fmt.size(Double(s.net.outTotal)))")
    if let b = s.battery {
        print("Pil %\(Int(b.percent)) \(b.statusText) sağlık \(Fmt.percent(b.health)) döngü \(b.cycles) güç \(Fmt.watts(s.power)) \(b.voltage)V \(b.amperage)A kalan \(b.minutesLeft.map(String.init) ?? "-") dk")
    }
    print("Sıcaklık CPU \(Fmt.temp(s.temps.cpu)) SSD \(Fmt.temp(s.temps.ssd)) Pil \(Fmt.temp(s.temps.battery)) termal \(thermalTitle(s.thermal))")
    print("Süreç \(s.processCount), grup \(s.apps.count)")
    for app in s.apps.prefix(12) {
        print("  \(app.name.padding(toLength: 28, withPad: " ", startingAt: 0)) cpu \(Fmt.appCPU(app.cpu)) bellek \(Fmt.mem(app.mem)) güç \(Fmt.watts(app.power)) gpu \(Fmt.num(app.gpu, 1)) ağ ↓\(Fmt.rate(app.netIn)) disk \(Fmt.rate(app.disk)) süreç \(app.procs)")
    }
    print("GPU'ya göre:", s.apps.sorted { $0.gpu > $1.gpu }.prefix(4).map { "\($0.name) \(Fmt.num($0.gpu, 1))" })
    print("Ağa göre:", s.apps.sorted { $0.net > $1.net }.prefix(4).map { "\($0.name) \(Fmt.rate($0.net))" })
    print("Projeler (\(s.projects.count)):")
    for project in s.projects {
        print("  \(project.name) [\(project.kind)] \(project.displayPath) portlar \(project.ports) süreç \(project.processes.map { "\($0.name)#\($0.id)" }) bellek \(Fmt.mem(project.mem))")
    }
}

if CommandLine.arguments.contains("--dump") {
    dump()
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
