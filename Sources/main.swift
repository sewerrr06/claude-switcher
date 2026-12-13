import AppKit
import Carbon.HIToolbox
import ServiceManagement

let claudeBundleID = "com.anthropic.claudefordesktop"
let home = FileManager.default.homeDirectoryForCurrentUser
let appSupport = home.appendingPathComponent("Library/Application Support")
let defaultClaudeDir = appSupport.appendingPathComponent("Claude").path
let configFile = appSupport.appendingPathComponent("ClaudeSwitcher/profiles.json")
let initialProfiles = [
    Profile(id: "personal", name: "Особистий", dataDir: nil),
    Profile(id: "work", name: "Робота", dataDir: appSupport.appendingPathComponent("Claude-Profiles/work").path),
]

/// Command-line arguments of a process, or nil when macOS won't let us read them.
func processArguments(_ pid: pid_t) -> [String]? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }

    // Layout: argc, executable path, NUL padding, then argc NUL-terminated arguments (environment follows).
    let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
    var index = MemoryLayout<Int32>.size
    while index < size && buffer[index] != 0 { index += 1 }
    while index < size && buffer[index] == 0 { index += 1 }
    var arguments: [String] = []
    while arguments.count < argc && index < size {
        let start = index
        while index < size && buffer[index] != 0 { index += 1 }
        arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
        index += 1
    }
    return arguments
}

/// nil when any running Claude can't be identified: better to refuse than to quit the wrong one.
func runningClaudes() -> [Instance]? {
    var result: [Instance] = []
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID) where !app.isTerminated {
        guard let arguments = processArguments(app.processIdentifier) else { return nil }
        result.append(Instance(pid: app.processIdentifier,
                               dataDir: dataDir(fromArguments: arguments, defaultDir: defaultClaudeDir)))
    }
    return result
}

func isAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0
}

func showError(_ message: String, _ details: String = "") {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = message
    alert.informativeText = details
    alert.runModal()
}

final class Switcher: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var profiles: [Profile] = []
    private var hotKeys: [EventHotKeyRef] = []
    private var switching = false
    private let skipConfirmKey = "skipQuitConfirmation"

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.button?.image = NSImage(systemSymbolName: "person.2.circle", accessibilityDescription: "Claude Switcher")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        installHotKeyHandler()
        reload()

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.updateTitle() }
        }
    }

    private func reload() {
        do {
            profiles = try loadProfiles(from: configFile, defaults: initialProfiles)
        } catch {
            showError("Не вдалося прочитати список профілів", "\(configFile.path)\n\n\(error.localizedDescription)")
        }
        registerHotKeys()
        updateTitle()
    }

    private func updateTitle() {
        let running = runningClaudes() ?? []
        let open = profiles.filter { profile in running.contains { matches($0, profile) } }
        statusItem.button?.title = open.isEmpty ? "" : " " + open.map(\.name).joined(separator: " + ")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        reload()
        menu.removeAllItems()
        let running = runningClaudes() ?? []
        for (index, profile) in profiles.enumerated() {
            let item = NSMenuItem(title: profile.name, action: #selector(pickProfile(_:)),
                                  keyEquivalent: index < 9 ? "\(index + 1)" : "")
            item.keyEquivalentModifierMask = [.control, .option]
            item.target = self
            item.representedObject = profile.id
            item.state = running.contains { matches($0, profile) } ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add(menu, "Додати профіль…", #selector(addProfile))
        add(menu, "Редагувати список профілів", #selector(editProfiles))
        let login = add(menu, "Запускати при вході в систему", #selector(toggleLoginItem))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add(menu, "Вийти з перемикача", #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func pickProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let profile = profiles.first(where: { $0.id == id }) else { return }
        switchTo(profile)
    }

    @objc private func addProfile() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Новий профіль"
        alert.informativeText = "Після першого відкриття увійди в потрібний акаунт."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Назва"
        alert.accessoryView = field
        alert.addButton(withTitle: "Додати")
        alert.addButton(withTitle: "Скасувати")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id = makeID(from: name, taken: profiles.map(\.id))
        let dir = appSupport.appendingPathComponent("Claude-Profiles/\(id)").path
        do {
            // Re-read first so a broken file is never replaced.
            var updated = try loadProfiles(from: configFile, defaults: initialProfiles)
            updated.append(Profile(id: id, name: name, dataDir: dir))
            try saveProfiles(updated, to: configFile)
            reload()
        } catch {
            showError("Не вдалося зберегти профіль", error.localizedDescription)
        }
    }

    @objc private func editProfiles() {
        NSWorkspace.shared.open([configFile],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showError("Не вдалося змінити автозапуск", error.localizedDescription)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Switching

    private func switchTo(_ profile: Profile) {
        guard !switching else { return }
        switching = true

        guard let before = runningClaudes() else { return abort("Не вдалося визначити, який Claude зараз відкритий") }
        if !plan(target: profile, running: before).quit.isEmpty && !confirmQuit(for: profile) {
            switching = false
            return
        }
        // The dialog may have stayed open for a while, so look again.
        guard let running = runningClaudes() else { return abort("Не вдалося визначити, який Claude зараз відкритий") }
        let quitting = plan(target: profile, running: running).quit
        for pid in quitting {
            NSRunningApplication(processIdentifier: pid)?.terminate()
        }
        waitForExit(quitting, deadline: Date().addingTimeInterval(30), then: profile)
    }

    private func abort(_ message: String, _ details: String = "") {
        switching = false
        showError(message, details)
        updateTitle()
    }

    private func confirmQuit(for profile: Profile) -> Bool {
        if UserDefaults.standard.bool(forKey: skipConfirmKey) { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Перемкнути на «\(profile.name)»?"
        alert.informativeText = "Відкритий зараз Claude закриється. Задачі, які в ньому виконуються, зупиняться."
        alert.addButton(withTitle: "Перемкнути")
        alert.addButton(withTitle: "Скасувати")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Більше не питати"
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        if confirmed && alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: skipConfirmKey)
        }
        return confirmed
    }

    /// Waits for the old Claude to exit. Never force-quits it.
    private func waitForExit(_ pids: [pid_t], deadline: Date, then profile: Profile) {
        if !pids.contains(where: isAlive) { return open(profile) }
        if Date() > deadline {
            return abort("Claude не закрився, перемикання скасовано",
                         "Заверши роботу в ньому або закрий його вручну (⌘Q) і спробуй ще раз.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.waitForExit(pids, deadline: deadline, then: profile)
        }
    }

    /// Launches the profile, or brings its window back if it is already the one running.
    private func open(_ profile: Profile) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else {
            return abort("Claude.app не знайдено")
        }
        guard let running = runningClaudes() else { return abort("Не вдалося визначити, який Claude зараз відкритий") }
        let alreadyOpen = running.contains { matches($0, profile) }
        if !alreadyOpen && !running.isEmpty {
            return abort("Відкрився інший Claude, перемикання скасовано", "Спробуй ще раз.")
        }
        if !alreadyOpen, let dir = profile.dataDir {
            do {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                return abort("Не вдалося створити папку профілю", error.localizedDescription)
            }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = launchArguments(for: profile)
        configuration.createsNewApplicationInstance = !alreadyOpen
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error { return self.abort("Не вдалося відкрити Claude", error.localizedDescription) }
                self.switching = false
                self.updateTitle()
            }
        }
    }

    // MARK: Hotkeys ⌃⌥1…⌃⌥9

    private func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let switcher = Unmanaged<Switcher>.fromOpaque(context!).takeUnretainedValue()
            let index = Int(key.id)
            DispatchQueue.main.async {
                if switcher.profiles.indices.contains(index) { switcher.switchTo(switcher.profiles[index]) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    private func registerHotKeys() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                      kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (index, code) in digits.prefix(profiles.count).enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x434C_5357), id: UInt32(index))
            RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), id,
                                GetApplicationEventTarget(), 0, &ref)
            if let ref { hotKeys.append(ref) }
        }
    }
}

// `--status` prints what the switcher sees and changes nothing in Claude.
if CommandLine.arguments.contains("--status") {
    guard let running = runningClaudes() else {
        print("Can't read the arguments of a running Claude")
        exit(1)
    }
    let profiles = (try? JSONDecoder().decode([Profile].self, from: Data(contentsOf: configFile))) ?? initialProfiles
    print("Running Claude processes: \(running.count)")
    for profile in profiles {
        let result = plan(target: profile, running: running)
        let action = result.activate == nil ? "launch" : "focus"
        print("\(profile.name): open=\(result.activate != nil); switching would quit \(result.quit.count) and \(action)")
    }
    exit(0)
}

let app = NSApplication.shared
let switcher = Switcher()
app.delegate = switcher
app.setActivationPolicy(.accessory)
app.run()
