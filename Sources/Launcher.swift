import AppKit
import SwiftUI
import Carbon.HIToolbox

@main
struct HearthSide {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let state = AppState()
    #if UI_CHECK
    lazy var panels = Overlays(gameID: "local.HearthSide.DisplayCheck")
    #else
    lazy var panels = Overlays()
    #endif
    private var window: NSWindow!
    private var item: NSStatusItem!
    private var eventHandler: EventHandlerRef?
    private var keyRefs: [EventHotKeyRef] = []
    private var lockItem: NSMenuItem!
    private var autoItem: NSMenuItem!
    private var previewItem: NSMenuItem!
    private var startItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        setupMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 572), styleMask: [.titled,.closable,.resizable,.miniaturizable], backing: .buffered, defer: false)
        window.title = "炉边记牌"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Ink.bg)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let view = NSHostingView(rootView: Dashboard(app: state, hover: panels.hover))
        view.sizingOptions = [.minSize]
        window.contentView = view
        window.center()
        panels.dashboard = window
        panels.fitDashboard(state)
        NotificationCenter.default.addObserver(self,selector:#selector(screenChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        state.refresh = { [weak self] in self?.redraw() }
        state.resetLayout = { [weak self] in guard let self else { return }; panels.reset(state) }
        #if !UI_CHECK
        registerKeys()
        #endif
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        Timer.scheduledTimer(withTimeInterval: 0.85, repeats: true) { [weak self] _ in
            guard let self, state.live != nil || state.preview else { return }
            panels.refresh(state, force: false)
        }
        state.start()
        showWindow()
        #if UI_CHECK
        runWindowCheck(window: window, state: state, overlays: panels)
        #endif
    }
    private func redraw() {
        panels.refresh(state)
        item.button?.toolTip = "炉边记牌 · " + state.status
    }
    @objc func frontChanged() {
        if state.preview && !NSApp.isActive { state.endPreview() }
        redraw()
    }
    @objc private func screenChanged() {
        scheduleFit()
    }
    private var pendingFit: DispatchWorkItem?
    private func scheduleFit() {
        pendingFit?.cancel()
        let update = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if NSEvent.pressedMouseButtons != 0 || window.inLiveResize {
                scheduleFit()
                return
            }
            panels.fitDashboard(state)
            redraw()
        }
        pendingFit = update
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:update)
    }
    func windowDidChangeScreen(_ notification:Notification) { scheduleFit() }
    func windowDidEndLiveResize(_ notification:Notification) { if state.preview { scheduleFit() } }
    func windowDidMove(_ notification:Notification) { if state.preview { scheduleFit() } }
    func windowWillClose(_ notification: Notification) { state.endPreview() }
    func windowWillMiniaturize(_ notification: Notification) { state.endPreview() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }
    @objc func showWindow() {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func startGame() { state.startGame() }
    @objc private func togglePreview() { showWindow(); state.togglePreview() }
    @objc private func toggleLock() { state.locked.toggle() }
    @objc private func togglePanels() {
        if state.preview { state.endPreview() } else { state.panelsOn.toggle() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        autoItem.state = state.panelsOn ? .on : .off
        lockItem.state = state.locked ? .on : .off
        previewItem.title = state.preview ? "结束预览" : "预览并移动浮窗"
        previewItem.isEnabled = state.preview || state.previewMatch != nil
        startItem.title = state.running ? "回到炉石传说" : state.starting ? "正在启动炉石传说…" : "启动炉石传说"
        startItem.isEnabled = !state.starting
    }
    private func setupMenu() {
        let bar = NSMenu()
        let first = bar.addItem(withTitle: "炉边记牌", action: nil, keyEquivalent: "")
        let main = NSMenu()
        main.addItem(withTitle: "显示主窗口", action: #selector(showWindow), keyEquivalent: "0").target = self
        main.addItem(.separator())
        main.addItem(withTitle: "隐藏炉边记牌", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        main.addItem(withTitle: "退出炉边记牌", action: #selector(quit), keyEquivalent: "q").target = self
        first.submenu = main
        let edit = NSMenu(title: "编辑")
        for (name,action,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        bar.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        let win = NSMenu(title: "窗口")
        win.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = win
        NSApp.mainMenu = bar
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: "炉边记牌")
        icon?.isTemplate = true
        item.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let button = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            button.target = self
            return button
        }
        startItem = add("启动炉石传说", #selector(startGame))
        _ = add("打开炉边记牌", #selector(showWindow))
        menu.addItem(.separator())
        autoItem = add("自动显示浮窗     ⌃⌥H", #selector(togglePanels))
        lockItem = add("锁定鼠标穿透     ⌃⌥L", #selector(toggleLock))
        previewItem = add("预览浮窗", #selector(togglePreview))
        menu.addItem(.separator())
        _ = add("退出炉边记牌", #selector(quit))
        item.menu = menu
    }
    private func registerKeys() {
        var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, ptr in
            guard let event, let ptr else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x48534445 else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<AppDelegate>.fromOpaque(ptr).takeUnretainedValue()
            if key.id == 1 { app.togglePanels() } else { app.toggleLock() }
            return noErr
        }, 1, &t, pointer, &eventHandler)
        guard result == noErr else { state.keysOK = false; return }
        for (id,code) in [kVK_ANSI_H, kVK_ANSI_L].enumerated() {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: 0x48534445, id: UInt32(id+1))
            let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { keyRefs.append(ref) }
            else { state.keysOK = false }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        for key in keyRefs { UnregisterEventHotKey(key) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
