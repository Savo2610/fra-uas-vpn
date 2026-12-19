import Cocoa
import Darwin

enum VPNState: Equatable {
    case disconnected
    case connecting
    case disconnecting
    case connected(tunnel: String, runtime: String)
    case reconnecting
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let cliPath = "/usr/local/bin/uni-vpn"
    private let userFilePath = "/etc/uni-vpn/user"
    private let urlFilePath = "/etc/uni-vpn/url"
    private let passFilePath = "/etc/uni-vpn/password"
    private let ocPidPath = "/var/run/uni-vpn-openconnect.pid"
    private let watchdogPidPath = "/var/run/uni-vpn-watchdog.pid"
    private let defaultVPNURL = "https://vpngate.frankfurt-university.de/pub-all"
    private let launchAgentLabel = "io.github.savo2610.uni-vpn-menu"
    private let showMenuNotification = Notification.Name("io.github.savo2610.uni-vpn-menu.showMenu")

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusHeaderItem = NSMenuItem(title: "Status wird geprüft…", action: nil, keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Verbinden", action: #selector(toggleVPN), keyEquivalent: "")
    private let restartItem = NSMenuItem(title: "Neu verbinden", action: #selector(restartVPN), keyEquivalent: "")
    private let credentialsItem = NSMenuItem(title: "Zugangsdaten…", action: #selector(openCredentials), keyEquivalent: "")
    private let logsItem = NSMenuItem(title: "Logs anzeigen", action: #selector(showLogs), keyEquivalent: "")
    private let autostartItem = NSMenuItem(title: "Bei Anmeldung starten", action: #selector(toggleAutostart), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Beenden", action: #selector(quitApp), keyEquivalent: "q")

    private var state: VPNState = .disconnected
    private var lastIconKey = ""
    private var busy = false
    private var pollTimer: Timer?
    private let workQueue = DispatchQueue(label: "io.github.savo2610.uni-vpn.cli", qos: .userInitiated)
    private var logWindowController: LogWindowController?
    private var credentialsWindowController: CredentialsWindowController?

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ensureSingleInstance() {
            NSApp.terminate(nil)
            return
        }

        setupMenuBar()
        observeSystemEvents()
        refreshStatus(forceUI: true)

        let timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.refreshStatus(forceUI: false)
        }
        timer.tolerance = 1.0
        pollTimer = timer

        if !hasCredentials() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.openCredentialsWindow(connectAfterSave: true)
            }
        }
    }

    private func ensureSingleInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let currentPID = ProcessInfo.processInfo.processIdentifier
        if running.contains(where: { $0.processIdentifier != currentPID }) {
            DistributedNotificationCenter.default().postNotificationName(
                showMenuNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            return true
        }
        return false
    }

    private func hasCredentials() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: userFilePath) && fm.fileExists(atPath: passFilePath)
    }

    private func hasOpenConnect() -> Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: "/opt/homebrew/bin/openconnect")
            || fm.isExecutableFile(atPath: "/usr/local/bin/openconnect")
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
        menu.delegate = self

        statusHeaderItem.isEnabled = false
        toggleItem.target = self
        restartItem.target = self
        credentialsItem.target = self
        logsItem.target = self
        autostartItem.target = self
        quitItem.target = self

        menu.addItem(statusHeaderItem)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(restartItem)
        menu.addItem(.separator())
        menu.addItem(credentialsItem)
        menu.addItem(logsItem)
        menu.addItem(autostartItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)

        updateUI()
    }

    private func observeSystemEvents() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowMenu),
            name: showMenuNotification,
            object: nil
        )
    }

    @objc private func handleWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refreshStatus(forceUI: true)
        }
    }

    @objc private func handleShowMenu() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.refreshStatus(forceUI: true)
            if !self.hasCredentials() {
                self.openCredentialsWindow(connectAfterSave: true)
            } else {
                self.statusItem.button?.performClick(nil)
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateAutostartMenuState()
        refreshStatus(forceUI: true)
    }

    private func updateAutostartMenuState() {
        autostartItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
    }

    private func updateUI() {
        guard let button = statusItem.button else { return }
        updateAutostartMenuState()

        let baseConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let iconKey: String
        switch state {
        case .disconnected: iconKey = "disconnected"
        case .connecting: iconKey = "connecting"
        case .disconnecting: iconKey = "disconnecting"
        case .reconnecting: iconKey = "reconnecting"
        case .connected: iconKey = "connected"
        }
        let iconChanged = (iconKey != lastIconKey)
        lastIconKey = iconKey

        switch state {
        case .disconnected:
            if iconChanged, let img = NSImage(systemSymbolName: "shield", accessibilityDescription: "Uni-VPN getrennt")?
                .withSymbolConfiguration(baseConfig) {
                img.isTemplate = true
                button.image = img
            }
            button.toolTip = "Uni-VPN: Getrennt"
            statusHeaderItem.title = hasCredentials() ? "Uni-VPN · Getrennt" : "Uni-VPN · Nicht eingerichtet"
            toggleItem.title = hasCredentials() ? "Verbinden" : "Einrichten & Verbinden…"
            toggleItem.isEnabled = !busy
            restartItem.isHidden = true

        case .connecting:
            if iconChanged, let img = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: "Uni-VPN verbindet")?
                .withSymbolConfiguration(baseConfig) {
                img.isTemplate = true
                button.image = img
            }
            button.toolTip = "Uni-VPN: Verbindet…"
            statusHeaderItem.title = "Uni-VPN · Verbindet…"
            toggleItem.title = "Verbindet…"
            toggleItem.isEnabled = false
            restartItem.isHidden = true

        case .disconnecting:
            if iconChanged, let img = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: "Uni-VPN trennt")?
                .withSymbolConfiguration(baseConfig) {
                img.isTemplate = true
                button.image = img
            }
            button.toolTip = "Uni-VPN: Trennt…"
            statusHeaderItem.title = "Uni-VPN · Trennt…"
            toggleItem.title = "Trennt…"
            toggleItem.isEnabled = false
            restartItem.isHidden = true

        case .reconnecting:
            if iconChanged {
                let colorConfig = baseConfig.applying(
                    NSImage.SymbolConfiguration(paletteColors: [.white, .systemOrange])
                )
                if let img = NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: "Uni-VPN verbindet neu")?
                    .withSymbolConfiguration(colorConfig) {
                    img.isTemplate = false
                    button.image = img
                }
            }
            button.toolTip = "Uni-VPN: Reconnect läuft…"
            statusHeaderItem.title = "Uni-VPN · Reconnect läuft…"
            toggleItem.title = "Trennen"
            toggleItem.isEnabled = !busy
            restartItem.isHidden = false
            restartItem.isEnabled = !busy

        case .connected(let tunnel, let runtime):
            if iconChanged {
                let colorConfig = baseConfig.applying(
                    NSImage.SymbolConfiguration(paletteColors: [.white, .systemGreen])
                )
                if let img = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: "Uni-VPN verbunden")?
                    .withSymbolConfiguration(colorConfig) {
                    img.isTemplate = false
                    button.image = img
                }
            }
            let ipOnly = tunnel.split(separator: " ").last.map(String.init) ?? tunnel
            let details = [ipOnly, runtime].filter { !$0.isEmpty }.joined(separator: " · ")
            button.toolTip = details.isEmpty ? "Uni-VPN: Verbunden" : "Uni-VPN: Verbunden (\(details))"
            statusHeaderItem.title = details.isEmpty ? "Verbunden" : "Verbunden · \(details)"
            toggleItem.title = "Trennen"
            toggleItem.isEnabled = !busy
            restartItem.isHidden = false
            restartItem.isEnabled = !busy
        }
    }

    private func runCLI(_ args: [String], completion: @escaping (Int32, String) -> Void) {
        workQueue.async { [cliPath] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cliPath)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                DispatchQueue.main.async {
                    completion(process.terminationStatus, output)
                }
            } catch {
                DispatchQueue.main.async {
                    completion(-1, error.localizedDescription)
                }
            }
        }
    }

    private func refreshStatus(forceUI: Bool = true) {
        if busy { return }
        let newState = readStatusNative()
        if forceUI || newState != state {
            state = newState
            updateUI()
        }
    }

    private func pidAlive(at path: String) -> (alive: Bool, startedAt: Date?) {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = pid_t(raw), pid > 0 else {
            return (false, nil)
        }
        let rc = Darwin.kill(pid, 0)
        guard rc == 0 || errno == EPERM else {
            return (false, nil)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let startedAt = attrs?[.modificationDate] as? Date
        return (true, startedAt)
    }

    private func activeVPNTunnel() -> String {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return "" }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            if let namePtr = ifa.ifa_name,
               let addrPtr = ifa.ifa_addr,
               addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: namePtr)
                if name.hasPrefix("utun") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let res = getnameinfo(
                        addrPtr,
                        socklen_t(addrPtr.pointee.sa_len),
                        &host,
                        socklen_t(host.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if res == 0 {
                        let ip = String(cString: host)
                        if ip.hasPrefix("10.") {
                            return "\(name) \(ip)"
                        }
                    }
                }
            }
            ptr = ifa.ifa_next
        }
        return ""
    }

    private func formatRuntime(since date: Date?) -> String {
        guard let date = date else { return "" }
        let total = max(0, Int(Date().timeIntervalSince(date)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private func readStatusNative() -> VPNState {
        let oc = pidAlive(at: ocPidPath)
        if oc.alive {
            return .connected(tunnel: activeVPNTunnel(), runtime: formatRuntime(since: oc.startedAt))
        }
        let wd = pidAlive(at: watchdogPidPath)
        if wd.alive {
            return .reconnecting
        }
        return .disconnected
    }

    @objc private func toggleVPN() {
        guard !busy else { return }
        switch state {
        case .connected, .reconnecting:
            disconnectVPN()
        case .disconnected:
            if !hasCredentials() {
                openCredentialsWindow(connectAfterSave: true)
            } else {
                connectVPN()
            }
        case .connecting, .disconnecting:
            break
        }
    }

    private func connectVPN() {
        if !hasOpenConnect() {
            showMissingOpenConnectAlert()
            return
        }

        busy = true
        state = .connecting
        updateUI()

        runCLI(["up"]) { [weak self] code, output in
            guard let self = self else { return }
            self.busy = false
            if code != 0 {
                self.state = .disconnected
                self.updateUI()
                self.showError(title: "Uni-VPN konnte nicht verbinden", message: output)
            } else {
                self.refreshStatus(forceUI: true)
            }
        }
    }

    private func disconnectVPN() {
        busy = true
        state = .disconnecting
        updateUI()

        runCLI(["down"]) { [weak self] code, output in
            guard let self = self else { return }
            self.busy = false
            if code != 0 {
                self.showError(title: "Fehler beim Trennen", message: output)
            }
            self.refreshStatus(forceUI: true)
        }
    }

    @objc private func restartVPN() {
        guard !busy else { return }
        busy = true
        state = .connecting
        updateUI()

        runCLI(["restart"]) { [weak self] code, output in
            guard let self = self else { return }
            self.busy = false
            if code != 0 {
                self.state = .disconnected
                self.updateUI()
                self.showError(title: "Neu verbinden fehlgeschlagen", message: output)
            } else {
                self.refreshStatus(forceUI: true)
            }
        }
    }

    @objc private func openCredentials() {
        openCredentialsWindow(connectAfterSave: false)
    }

    private func prefilledUser() -> String {
        if let saved = try? String(contentsOfFile: userFilePath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            return saved
        }
        let fortiPlist = "/Library/Application Support/Fortinet/FortiClient/conf/vpn.plist"
        if let data = FileManager.default.contents(atPath: fortiPlist),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let profiles = plist["Profiles"] as? [String: Any] {
            for value in profiles.values {
                if let profile = value as? [String: Any],
                   let user = profile["User"] as? String, !user.isEmpty {
                    return user
                }
            }
        }
        return ""
    }

    private func prefilledURL() -> String {
        if let saved = try? String(contentsOfFile: urlFilePath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            return saved
        }
        return defaultVPNURL
    }

    private func openCredentialsWindow(connectAfterSave: Bool) {
        if credentialsWindowController == nil {
            credentialsWindowController = CredentialsWindowController()
        }
        credentialsWindowController?.present(
            initialUser: prefilledUser(),
            initialURL: prefilledURL(),
            connectAfterSave: connectAfterSave
        ) { [weak self] user, url, password, shouldConnect in
            self?.saveCredentials(user: user, url: url, password: password, connectAfterSave: shouldConnect)
        }
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func saveCredentials(user: String, url: String, password: String, connectAfterSave: Bool) {
        let fm = FileManager.default
        let stagingDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("uni-vpn-setup-\(UUID().uuidString)")

        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let userURL = stagingDir.appendingPathComponent("user")
            let vpnURLFile = stagingDir.appendingPathComponent("url")
            let passURL = stagingDir.appendingPathComponent("password")

            try (user + "\n").write(to: userURL, atomically: true, encoding: .utf8)
            try (url + "\n").write(to: vpnURLFile, atomically: true, encoding: .utf8)
            try (password + "\n").write(to: passURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passURL.path)
        } catch {
            try? fm.removeItem(at: stagingDir)
            showError(title: "Speichern fehlgeschlagen", message: error.localizedDescription)
            return
        }

        let helperPath = Bundle.main.path(forResource: "save-credentials", ofType: "sh") ?? ""
        let bundledCLI = Bundle.main.path(forResource: "uni-vpn", ofType: nil) ?? ""
        guard !helperPath.isEmpty else {
            try? fm.removeItem(at: stagingDir)
            showError(title: "Setup-Helper fehlt", message: "Bitte Uni-VPN.app neu installieren.")
            return
        }

        let shellCmd = "/bin/bash \(shellQuote(helperPath)) \(shellQuote(stagingDir.path)) \(shellQuote(NSUserName())) \(shellQuote(bundledCLI))"
        let appleScriptEscaped = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(appleScriptEscaped)\" with administrator privileges"

        workQueue.async { [weak self] in
            var errorDict: NSDictionary?
            let script = NSAppleScript(source: source)
            let result = script?.executeAndReturnError(&errorDict)
            try? FileManager.default.removeItem(at: stagingDir)

            DispatchQueue.main.async {
                guard let self = self else { return }
                if result == nil {
                    let errNum = errorDict?[NSAppleScript.errorNumber] as? Int ?? 0
                    if errNum != -128 {
                        let msg = errorDict?[NSAppleScript.errorMessage] as? String ?? "Unbekannter Fehler."
                        self.showError(title: "Zugangsdaten konnten nicht gespeichert werden", message: msg)
                    }
                    return
                }
                self.credentialsWindowController?.close()
                self.refreshStatus(forceUI: true)
                if connectAfterSave {
                    self.connectVPN()
                }
            }
        }
    }

    @objc private func showLogs() {
        if logWindowController == nil {
            logWindowController = LogWindowController(cliRunner: { [weak self] cb in
                self?.runCLI(["logs"], completion: { _, out in cb(out) })
            })
        }
        logWindowController?.showAndReload()
    }

    @objc private func toggleAutostart() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentURL.path) {
            try? fm.removeItem(at: launchAgentURL)
        } else {
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let execPath = Bundle.main.executablePath ?? "/Applications/Uni-VPN.app/Contents/MacOS/UniVPN"
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL)
            }
        }
        updateAutostartMenuState()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func showMissingOpenConnectAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "openconnect nicht installiert"
        alert.informativeText = "Bitte einmalig im Terminal ausführen:\n\nbrew install openconnect"
        alert.addButton(withTitle: "Befehl kopieren")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install openconnect", forType: .string)
        }
    }

    private func showError(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message.isEmpty ? "Unbekannter Fehler." : message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

final class CredentialsWindowController: NSWindowController {
    private let userField = NSTextField()
    private let passField = NSSecureTextField()
    private let urlField = NSTextField()
    private let saveButton = NSButton(title: "Speichern", target: nil, action: nil)
    private var connectAfterSave = true
    private var onSubmit: ((String, String, String, Bool) -> Void)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 214),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Uni-VPN · Zugangsdaten"
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI(in: window)
    }

    required init?(coder: NSCoder) { nil }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func buildUI(in window: NSWindow) {
        let root = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView = root

        let userLabel = makeLabel("Benutzername")
        let passLabel = makeLabel("Passwort")
        let urlLabel = makeLabel("Server")

        userField.placeholderString = "z. B. uas0001234"
        passField.placeholderString = "Uni-Passwort"
        urlField.placeholderString = "https://vpngate.frankfurt-university.de/pub-all"

        for field in [userField, passField, urlField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(field)
        }
        for label in [userLabel, passLabel, urlLabel] {
            root.addSubview(label)
        }

        let cancelButton = NSButton(title: "Abbrechen", target: self, action: #selector(handleCancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(cancelButton)
        root.addSubview(saveButton)

        NSLayoutConstraint.activate([
            userLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            userLabel.widthAnchor.constraint(equalToConstant: 96),
            userLabel.centerYAnchor.constraint(equalTo: userField.centerYAnchor),

            userField.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            userField.leadingAnchor.constraint(equalTo: userLabel.trailingAnchor, constant: 12),
            userField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            passLabel.leadingAnchor.constraint(equalTo: userLabel.leadingAnchor),
            passLabel.widthAnchor.constraint(equalTo: userLabel.widthAnchor),
            passLabel.centerYAnchor.constraint(equalTo: passField.centerYAnchor),

            passField.topAnchor.constraint(equalTo: userField.bottomAnchor, constant: 12),
            passField.leadingAnchor.constraint(equalTo: userField.leadingAnchor),
            passField.trailingAnchor.constraint(equalTo: userField.trailingAnchor),

            urlLabel.leadingAnchor.constraint(equalTo: userLabel.leadingAnchor),
            urlLabel.widthAnchor.constraint(equalTo: userLabel.widthAnchor),
            urlLabel.centerYAnchor.constraint(equalTo: urlField.centerYAnchor),

            urlField.topAnchor.constraint(equalTo: passField.bottomAnchor, constant: 12),
            urlField.leadingAnchor.constraint(equalTo: userField.leadingAnchor),
            urlField.trailingAnchor.constraint(equalTo: userField.trailingAnchor),

            saveButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            saveButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),

            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10),
            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor)
        ])
    }

    func present(
        initialUser: String,
        initialURL: String,
        connectAfterSave: Bool,
        onSubmit: @escaping (String, String, String, Bool) -> Void
    ) {
        self.connectAfterSave = connectAfterSave
        self.onSubmit = onSubmit
        userField.stringValue = initialUser
        urlField.stringValue = initialURL
        passField.stringValue = ""
        saveButton.title = connectAfterSave ? "Speichern & Verbinden" : "Speichern"

        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if initialUser.isEmpty {
            window?.makeFirstResponder(userField)
        } else {
            window?.makeFirstResponder(passField)
        }
    }

    @objc private func handleCancel() {
        close()
    }

    @objc private func handleSave() {
        let user = userField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = passField.stringValue
        let url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !pass.isEmpty, !url.isEmpty else {
            NSSound.beep()
            return
        }
        onSubmit?(user, url, pass, connectAfterSave)
    }
}

final class LogWindowController: NSWindowController {
    private let textView = NSTextView()
    private let cliRunner: (@escaping (String) -> Void) -> Void

    init(cliRunner: @escaping (@escaping (String) -> Void) -> Void) {
        self.cliRunner = cliRunner

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 400),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Uni-VPN Logs"
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)
        buildContent(in: window)
    }

    required init?(coder: NSCoder) { nil }

    private func buildContent(in window: NSWindow) {
        let root = NSView(frame: window.contentRect(forFrameRect: window.frame))
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = root

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        scrollView.documentView = textView

        let refreshButton = NSButton(title: "Aktualisieren", target: self, action: #selector(reloadLogs))
        refreshButton.bezelStyle = .rounded
        refreshButton.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scrollView)
        root.addSubview(refreshButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: refreshButton.topAnchor, constant: -10),
            refreshButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            refreshButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
    }

    func showAndReload() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reloadLogs()
    }

    @objc func reloadLogs() {
        textView.string = "Lade Logs…"
        cliRunner { [weak self] output in
            self?.textView.string = output.isEmpty ? "Keine Logs vorhanden." : output
            self?.textView.scrollToEndOfDocument(nil)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
