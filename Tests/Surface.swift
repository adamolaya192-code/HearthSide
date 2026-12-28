import AppKit

// Separate native process to exercise floating windows across applications and Spaces.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let rect = NSScreen.main!.visibleFrame.insetBy(dx: 95, dy: 64)
let scene = NSWindow(contentRect: rect, styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
scene.collectionBehavior = [.fullScreenPrimary]
scene.backgroundColor = NSColor(calibratedRed: 0.10, green: 0.15, blue: 0.17, alpha: 1)
scene.title = "炉边记牌 · 浮窗显示测试"
let label = NSTextField(labelWithString: "正在检查窗口与全屏模式，几秒后自动关闭")
label.font = .systemFont(ofSize: 17, weight: .medium)
label.textColor = .white
label.translatesAutoresizingMaskIntoConstraints = false
let view = scene.contentView!
view.addSubview(label)
NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor),label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
scene.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now()+1.9) { scene.toggleFullScreen(nil) }
DispatchQueue.main.asyncAfter(deadline: .now()+5.6) { app.terminate(nil) }
app.run()
