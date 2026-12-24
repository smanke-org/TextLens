import AppKit
import TextLensKit
import SwiftUI

/// Settings in an AppKit window with the standard toolbar tabs (an icon above each
/// label), so the Dock menu and the menu bar item can open it (SwiftUI's Settings
/// scene can't be opened from AppKit).
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()

    private var window: NSWindow?

    func show(tab: String? = nil) {
        if window == nil {
            let tabs = SettingsTabs()
            let window = NSWindow(contentViewController: tabs)
            // Resizable as well as scrolling: drag it bigger to see more of a pane at once.
            window.styleMask = [.titled, .closable, .resizable]
            window.contentMinSize = SettingsTabs.minimumSize
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
            #if DEBUG
            // Debug builds only: `TEXTLENS_SETTINGS_TAB=Privacy` opens on that pane, for checking it.
            if tab == nil, let debugTab = ProcessInfo.processInfo.environment["TEXTLENS_SETTINGS_TAB"] { tabs.select(debugTab) }
            #endif
        }
        if let tab, let tabs = window?.contentViewController as? SettingsTabs { tabs.select(tab) }
        AppPresence.willShowWindow()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        #if !APPSTORE
        // After an update whose notes weren't seen yet.
        if let window { WhatsNew.shared.present(on: window) }
        #endif
    }

    #if !APPSTORE
    /// This version's release notes, when asked for from Settings.
    func showWhatsNew() {
        if let window { WhatsNew.shared.present(on: window, asked: true) }
    }
    #endif

    #if DEBUG
    var debugWindow: NSWindow? { window }
    #endif

    func windowWillClose(_ notification: Notification) {}

    /// A size the user dragged to is kept for every pane, and next time.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window else { return }
        SettingsTabs.chosenSize = window.contentRect(forFrameRect: window.frame).size
    }
}

/// One toolbar item per pane; the window resizes to fit each pane and takes its name
/// as the title, the way macOS's own Settings windows behave.
@MainActor
final class SettingsTabs: NSTabViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        transitionOptions = [.crossfade, .allowUserInteraction]
        add("General", "gearshape", GeneralSettings())
        add("Capture", "text.viewfinder", CaptureSettings())
        add("Translate", "translate", TranslateSettings())
        add("Watch", "eye", WatchSettings())
        add("History", "clock.arrow.circlepath", HistorySettings())
        add("Activity", "chart.bar.xaxis", ActivitySettings())
        add("Shortcuts", "keyboard", ShortcutSettings())
        add("Privacy", "hand.raised", PrivacySettings())
    }

    required init?(coder: NSCoder) { fatalError() }

    private func add(_ title: String, _ symbol: String, _ view: some View) {
        let pane = VStack(spacing: 0) {
            view
            // The version in the middle, the round Help button in the corner, as macOS does.
            ZStack {
                Text("\(AppInfo.name) \(AppInfo.displayVersion)")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    HelpButton(topic: Help.topic(forSettingsTab: title)).fixedSize()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        // Each pane gets its natural height, capped to the screen, with the Form scrolling
        // inside. Letting SwiftUI size the window to the Form's full height crashed once
        // a pane grew taller than the screen: AppKit clamped the window, SwiftUI asked to
        // grow again, and AppKit aborted the update-constraints loop. It fills whatever
        // size the user drags the window to.
        let hosting = NSHostingController(rootView: pane.frame(minWidth: Self.width, maxWidth: .infinity,
                                                               maxHeight: .infinity))
        hosting.sizingOptions = []
        hosting.title = title
        let item = NSTabViewItem(viewController: hosting)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        addTabViewItem(item)
        naturalHeight[item] = { NSHostingView(rootView: pane.frame(width: Self.width)).fittingSize.height }
        fit(item)
    }

    /// Measures a pane on a throwaway hosting view, so the window never follows SwiftUI.
    private var naturalHeight: [NSTabViewItem: () -> CGFloat] = [:]

    /// The width panes are laid out for, and the smallest the window can be dragged to.
    static let width: CGFloat = 520
    static let minimumSize = NSSize(width: width, height: 280)

    /// The content size the user last dragged the window to (per Mac, not synced), or nil
    /// while they haven't: then each pane opens at its own height.
    static var chosenSize: NSSize? {
        get { AppDefaults.store.string(forKey: "settings.contentSize").map(NSSizeFromString) }
        set { AppDefaults.store.set(newValue.map(NSStringFromSize), forKey: "settings.contentSize") }
    }

    /// Sizes a pane before it's shown (re-measured each time, as panes change), no taller
    /// than the screen; once the user has dragged the window to a size, every pane opens at
    /// that size instead, and scrolls when it holds more.
    private func fit(_ item: NSTabViewItem) {
        guard let height = naturalHeight[item]?() else { return }
        let screen = (isViewLoaded ? view.window?.screen : nil) ?? NSScreen.main
        let available = (screen?.visibleFrame.height ?? 800) - 120
        var size = NSSize(width: Self.width, height: min(height, available))
        if let chosen = Self.chosenSize {
            size = NSSize(width: max(chosen.width, Self.minimumSize.width),
                          height: min(max(chosen.height, Self.minimumSize.height), available))
        }
        item.viewController?.preferredContentSize = size
    }

    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        if let tabViewItem { fit(tabViewItem) }
        super.tabView(tabView, willSelect: tabViewItem)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        selectionChanged()
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        selectionChanged()
    }

    func select(_ label: String) {
        if let index = tabViewItems.firstIndex(where: { $0.label == label }) { selectedTabViewItemIndex = index }
    }

    private func selectionChanged() {
        let item = tabViewItems[selectedTabViewItemIndex]
        view.window?.title = item.label
    }
}

/// A slider with its label and current value. While it is being dragged, `onEditing`
/// can turn on a live preview.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: (Double) -> String
    var onEditing: (Bool) -> Void = { _ in }

    var body: some View {
        LabeledContent(title) {
            HStack {
                // Rounded here rather than with Slider's `step`, which draws a tick
                // mark for every step.
                Slider(value: Binding(get: { value }, set: { new in
                    value = step.map { (new / $0).rounded() * $0 } ?? new
                }), in: range, onEditingChanged: onEditing)
                Text(format(value)).monospacedDigit().frame(width: 58, alignment: .trailing).foregroundStyle(.secondary)
            }
        }
    }
}

private func seconds(_ v: Double) -> String { v < 10 ? String(format: "%.1f s", v) : "\(Int(v)) s" }
private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

// MARK: - Capture

struct CaptureSettings: View {
    @State private var prefs = Preferences.shared
    @State private var screenGranted = ScreenAccess.granted
    private let languages = Recognizer.supportedLanguages()

    var body: some View {
        Form {
            if !screenGranted {
                Section {
                    Label("TextLens needs Screen Recording access to read the screen. Turn on TextLens in Screen & System Audio Recording.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Open Privacy Settings") {
                        if !ScreenAccess.request() { ScreenAccess.openSettings() }
                    }
                }
            }
            Section {
                Toggle("Keep line breaks", isOn: $prefs.keepLineBreaks)
                Text(prefs.keepLineBreaks
                     ? "Text is copied line for line, as it appears on screen."
                     : "Lines that wrap are joined into paragraphs; lists, tables and headings keep their own lines.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Additive clipboard", isOn: $prefs.additiveClipboard)
                Text("Each capture is added below what's already on the clipboard, so you can collect several pieces and paste them at once.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Open links automatically", isOn: $prefs.openLinks)
            } header: {
                Text("Copying")
            }
            Section("Recognition") {
                Picker("Language", selection: $prefs.recognitionLanguage) {
                    Text("Automatic").tag("")
                    Divider()
                    ForEach(languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Toggle("Detect the language automatically", isOn: $prefs.autoDetectLanguage)
                    .disabled(!prefs.recognitionLanguage.isEmpty)
                Picker("Recognition", selection: $prefs.accurateRecognition) {
                    Text("Accurate").tag(true)
                    Text("Fast").tag(false)
                }
                .pickerStyle(.segmented)
                Toggle("Correct spelling with the language's dictionary", isOn: $prefs.languageCorrection)
                LabeledContent("Custom words") {
                    TextField("", text: $prefs.customWords, prompt: Text("e.g. TextLens, Kubernetes, ibuprofen"))
                }
                Text("Names and jargon, separated by commas. Recognition prefers these over the dictionary.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Feedback") {
                Toggle("Play a sound", isOn: $prefs.playSound)
                Toggle("Show a note when text is copied", isOn: $prefs.showNotice)
                Toggle("Read text aloud after capture", isOn: $prefs.speakAfterCapture)
                ValueSlider(title: "Speaking rate", value: $prefs.speechRate, range: 0.1...0.9, format: percent) { editing in
                    if !editing { Speech.shared.speak("TextLens reads captured text at this speed.") }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenGranted = ScreenAccess.granted
        }
    }
}

// MARK: - Translate

struct TranslateSettings: View {
    @State private var prefs = Preferences.shared
    @State private var translator = Translator.shared

    var body: some View {
        Form {
            Section {
                Picker("Translate into", selection: $prefs.targetLanguage) {
                    Text("My Mac's language (\(Translator.name(Locale.current.language)))").tag("")
                    Divider()
                    ForEach(translator.languages, id: \.minimalIdentifier) { language in
                        Text(Translator.name(language)).tag(language.minimalIdentifier)
                    }
                }
                Picker("After translating, copy", selection: $prefs.translationCopy) {
                    ForEach(TranslationCopy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Translation runs on this Mac with Apple's translation languages. The first time you use a pair of languages, macOS offers to download them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ValueSlider(title: "Check for new text every", value: $prefs.liveInterval, range: 0.5...5, step: 0.5, format: seconds)
                Picker("Show the translation", selection: $prefs.liveCoversOriginal) {
                    Text("In a panel next to the area").tag(false)
                    Text("Over the original text").tag(true)
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Live translation")
            } footer: {
                Text("Live translation keeps reading an area, such as subtitles or a chat, and translates whenever its text changes. Press its shortcut again or choose Stop Live Translation to end it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await translator.loadLanguages() }
    }
}

// MARK: - Watch

struct WatchSettings: View {
    @State private var prefs = Preferences.shared
    @State private var watches = WatchManager.shared
    @State private var updater = AutoUpdater.shared

    var body: some View {
        Form {
            Section {
                if watches.watches.isEmpty {
                    Text("Nothing is being watched. Choose Watch Area for Changes… from the menu or press \(prefs.watchHotKey?.display ?? "its shortcut"), then drag over the area.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(watches.watches) { watch in
                        LabeledContent {
                            Button("Stop") { watches.stop(watch) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(watch.name)
                                Text("\(watch.summary.capitalizedFirst) · every \(WatchManager.format(watch.interval)) · \(watch.changes) alert\(watch.changes == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Watched areas")
            }
            Section {
                Toggle("Play a sound when an alert fires", isOn: $prefs.watchSound)
                Toggle("Save each alert to History", isOn: $prefs.watchSaveToHistory)
                Toggle("Outline watched areas on screen", isOn: $prefs.watchShowOutline)
                    .onChange(of: prefs.watchShowOutline) { WatchManager.shared.refreshOutlines() }
                if !updater.notificationsAllowed {
                    LabeledContent {
                        Button("Open Notification Settings") { AutoUpdater.openNotificationSettings() }
                    } label: {
                        Label("Notifications are off for TextLens, so alerts only play a sound and show in History.",
                              systemImage: "bell.slash").foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("Alerts")
            } footer: {
                Text("Watching reads the area every few seconds on this Mac. Small flickers are ignored: a change has to show up twice in a row before it counts. Watches stop when TextLens quits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { updater.refreshNotificationStatus() }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - History

struct HistorySettings: View {
    @State private var prefs = Preferences.shared
    @State private var store = HistoryStore.shared
    @State private var confirmClear = false
    @State private var settingsSync = SettingsSync.shared
    @State private var historySync = HistorySync.shared

    var body: some View {
        Form {
            Section {
                Toggle("Keep a history of captures", isOn: $prefs.historyEnabled)
                Toggle("Save a picture of each capture", isOn: $prefs.historySaveImages)
                    .disabled(!prefs.historyEnabled)
                Picker("Keep up to", selection: $prefs.historyMaxCount) {
                    ForEach([100, 500, 1000, 5000, 20000], id: \.self) { Text("\($0) captures").tag($0) }
                }
                .onChange(of: prefs.historyMaxCount) { store.prune() }
                Picker("Remove captures older than", selection: $prefs.historyMaxDays) {
                    Text("Never").tag(0)
                    Text("1 day").tag(1); Text("1 week").tag(7); Text("30 days").tag(30); Text("1 year").tag(365)
                }
                .onChange(of: prefs.historyMaxDays) { store.prune() }
            } footer: {
                Text("Pinned captures are kept no matter what.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Sync history with your other Macs", isOn: $prefs.historySync)
                    .disabled(!prefs.historyEnabled)
                if prefs.historySync && prefs.historyEnabled {
                    if !settingsSync.isEnabled {
                        Text("Turn on “Sync settings with your other Macs” in General to start.")
                            .foregroundStyle(.secondary)
                    } else if !settingsSync.isReady {
                        Text("Waiting for your sync passphrase in General.").foregroundStyle(.secondary)
                    } else if let error = historySync.lastError {
                        Text(error).foregroundStyle(.red)
                    } else {
                        LabeledContent {
                            Button("Sync Now") { historySync.syncNow() }
                        } label: {
                            if historySync.pendingUploads > 0 {
                                Text("Uploading \(historySync.pendingUploads) capture\(historySync.pendingUploads == 1 ? "" : "s")…")
                            } else if let date = historySync.lastSynced {
                                Text("Synced \(date.formatted(date: .omitted, time: .shortened))")
                            } else {
                                Text("Waiting for iCloud…")
                            }
                        }
                    }
                }
            } footer: {
                Text("Captures, translations and their pictures go to every Mac where you use TextLens with sync on, end-to-end encrypted with your sync passphrase. Deleting or clearing a capture removes it everywhere.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("\(store.entries.count) capture\(store.entries.count == 1 ? "" : "s") saved") {
                    HStack {
                        Button("Show History") { HistoryWindow.shared.show() }
                        Button("Clear…") { confirmClear = true }.disabled(store.entries.isEmpty)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear your capture history?", isPresented: $confirmClear) {
            Button("Clear All but Pinned", role: .destructive) { store.clear(keepPinned: true) }
            Button("Clear Everything", role: .destructive) { store.clear(keepPinned: false) }
        } message: {
            Text(historySync.isActive
                 ? "Captured text and pictures are deleted from this Mac and your other Macs. This can't be undone."
                 : "Captured text and pictures are deleted from this Mac. This can't be undone.")
        }
    }
}

// MARK: - Shortcuts

struct ShortcutSettings: View {
    @State private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Capture text") { ShortcutRecorder(hotKey: $prefs.captureTextHotKey, action: .captureText) }
                LabeledContent("Capture the same area again") { ShortcutRecorder(hotKey: $prefs.captureAgainHotKey, action: .captureAgain) }
                LabeledContent("Read QR or bar code") { ShortcutRecorder(hotKey: $prefs.captureCodeHotKey, action: .captureCode) }
                LabeledContent("Capture and translate") { ShortcutRecorder(hotKey: $prefs.translateHotKey, action: .translate) }
                LabeledContent("Live translate (start/stop)") { ShortcutRecorder(hotKey: $prefs.liveTranslateHotKey, action: .liveTranslate) }
                LabeledContent("Watch an area") { ShortcutRecorder(hotKey: $prefs.watchHotKey, action: .watch) }
                LabeledContent("Show history") { ShortcutRecorder(hotKey: $prefs.historyHotKey, action: .history) }
            } footer: {
                Text("Click a shortcut to set it: pick the modifier keys and type a key, or press the shortcut. Shortcuts need ⌘, ⌥ or ⌃, except F-keys. Keys another shortcut has are moved here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @State private var prefs = Preferences.shared
    @State private var presence = PresenceSettings.shared
    @State private var hub = MenuHub.shared
    @State private var login = LaunchAtLogin.shared
    @State private var confirmReset = false
    @State private var sync = SettingsSync.shared
    @State private var updater = AutoUpdater.shared

    private var updateFooter: String {
        switch updater.policy {
        case .automatic:
            "TextLens checks \(updater.interval.phrase). A new version installs itself when no area is being watched or live-translated, TextLens hasn't been used for 30 minutes, no app is presenting or keeping the screen awake, and your Mac hasn't been used for 2 minutes. You'll get a notification when it's done."
        case .ask:
            "TextLens checks \(updater.interval.phrase) and sends a notification when a new version is out. Nothing installs until you choose to."
        case .off:
            "TextLens won't look for updates on its own. Use Check Now whenever you like."
        }
    }

    var body: some View {
        Form {
            AppearanceSection(appName: "TextLens") { SettingsSync.shared.localDidChange() }
            Section("Where TextLens appears") {
                Toggle("Show in Dock", isOn: $presence.showInDock)
                if !presence.showInDock {
                    Text(AppPresence.dockNote)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Show in menu bar", isOn: $presence.showInMenuBar)
                #if !APPSTORE
                Toggle("Put in ToolHUD’s menu while ToolHUD is running", isOn: $hub.foldIntoToolHUD)
                    .help("ToolHUD shows this menu as a submenu of its own, and TextLens’s icon leaves the menu bar until ToolHUD quits.")
                #endif
                if !presence.showInDock && !presence.showInMenuBar {
                    Text(AppPresence.hiddenEverywhereNote(appName: "TextLens", settingsName: "Settings"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Open TextLens at login", isOn: Binding(get: { login.isEnabled }, set: { login.set($0) }))
                if login.needsApproval {
                    Button("Allow in Login Items…") { login.openLoginItemsSettings() }
                }
                if let error = login.lastError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                Toggle("Ask before quitting", isOn: $prefs.confirmQuit)
                    .help("Quitting TextLens asks first, so a stray ⌘Q doesn't stop the capture shortcuts or a watch.")
            }
            Section {
                Toggle("Sync settings with your other Macs", isOn: $sync.isEnabled)
                if sync.isEnabled {
                    if sync.keyState == .ready {
                        LabeledContent {
                            Button("Sync Now") { sync.syncNow() }
                        } label: {
                            if let error = sync.lastError {
                                Text(error).foregroundStyle(.red)
                            } else if let date = sync.lastSynced {
                                Text("Synced \(date.formatted(date: .omitted, time: .shortened))\(sync.lastSource.map { $0 == SettingsSync.deviceName ? "" : " from \($0)" } ?? "")")
                            } else {
                                Text("Waiting for iCloud…")
                            }
                        }
                        SyncPassphraseForm(mode: .change)
                    } else if let error = sync.lastError {
                        Text(error).foregroundStyle(.red)
                    } else if sync.keyState == .waitingForKeyring {
                        Text("Checking iCloud…").foregroundStyle(.secondary)
                    } else {
                        SyncPassphraseForm(mode: sync.keyState == .needsPassphrase ? .enter : .create)
                            .id(sync.keyState == .needsPassphrase)
                    }
                }
            } header: {
                Text("iCloud")
            } footer: {
                Text("Shortcuts, recognition, translation and other settings follow you to every Mac signed in to the same iCloud account with sync turned on, and Activity adds up their captures. Your capture history comes along too unless you turn that off in History. Everything is encrypted on this Mac with your sync passphrase before it reaches iCloud. Open at login stays on each Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #if !APPSTORE
            Section {
                Picker("When an update is available", selection: $updater.policy) {
                    ForEach(UpdatePolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if updater.policy != .off {
                    UpdateIntervalPicker(interval: $updater.interval)
                }
                if let staged = updater.staged {
                    LabeledContent("Version \(staged.version) is ready") {
                        Button("Install Now") { updater.installNow() }
                    }
                }
                LabeledContent("Version \(AppInfo.displayVersion)") {
                    HStack {
                        Button("What's New…") { SettingsWindow.shared.showWhatsNew() }
                        Button("Check Now") { UpdateController.checkForUpdates() }
                    }
                }
                if let error = updater.lastError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                if updater.policy != .off && !updater.notificationsAllowed {
                    LabeledContent {
                        Button("Open Notification Settings") { AutoUpdater.openNotificationSettings() }
                    } label: {
                        Label("Notifications are off for TextLens, so update news only shows in the menu.",
                              systemImage: "bell.slash").foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text(updateFooter).font(.caption).foregroundStyle(.secondary)
            }
            #endif
            Section {
                LabeledContent("All TextLens settings") {
                    Button("Reset to Defaults…") { confirmReset = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { login.refresh(); updater.refreshNotificationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updater.refreshNotificationStatus()
        }
        .confirmationDialog("Reset TextLens settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                prefs.resetToDefaults()
                HotKeyCenter.shared.apply()
            }
        } message: {
            Text("Shortcuts and options go back to how TextLens started. Your history, where TextLens appears and login stay as they are.")
        }
    }
}

/// Sets up, enters or changes the sync passphrase.
struct SyncPassphraseForm: View {
    enum Mode { case create, enter, change, startOver }

    @State var mode: Mode
    @State private var sync = SettingsSync.shared
    @State private var passphrase = ""
    @State private var confirm = ""
    @State private var working = false
    @State private var error: String?
    @State private var changing = false
    @State private var confirmStartOver = false

    private var needsConfirm: Bool { mode != .enter }
    private var valid: Bool {
        mode == .enter ? !passphrase.isEmpty : passphrase.count >= 8 && confirm == passphrase
    }

    var body: some View {
        if mode == .change && !changing {
            LabeledContent("Encrypted with your sync passphrase") {
                Button("Change Passphrase…") { changing = true }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(prompt).fixedSize(horizontal: false, vertical: true)
                SecureField("", text: $passphrase, prompt: Text(mode == .enter ? "Passphrase" : "New passphrase"))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .textContentType(mode == .enter ? .password : .newPassword)
                    .onSubmit { if valid && !needsConfirm { submit() } }
                if needsConfirm {
                    SecureField("", text: $confirm, prompt: Text("Confirm passphrase"))
                        .labelsHidden().textFieldStyle(.roundedBorder)
                        .textContentType(.newPassword)
                        .onSubmit { if valid { submit() } }
                    if !passphrase.isEmpty && passphrase.count < 8 {
                        Text("At least 8 characters.").font(.caption).foregroundStyle(.secondary)
                    } else if !confirm.isEmpty && confirm != passphrase {
                        Text("The passphrases don't match.").font(.caption).foregroundStyle(.red)
                    }
                }
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
                HStack {
                    if mode == .enter {
                        Button("Forgot It? Start Over…") { confirmStartOver = true }
                    }
                    if mode == .change || mode == .startOver {
                        Button("Cancel") { reset(to: mode == .startOver ? .enter : .change) }
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button(buttonTitle) { submit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!valid || working)
                }
            }
            .padding(.vertical, 4)
            .confirmationDialog("Start over with a new passphrase?", isPresented: $confirmStartOver) {
                Button("Start Over", role: .destructive) { reset(to: .startOver) }
            } message: {
                Text("The encrypted settings in iCloud are replaced with this Mac's, and your other Macs will ask for the new passphrase.")
            }
        }
    }

    private var prompt: String {
        switch mode {
        case .create: "Choose a sync passphrase. Your settings and history are encrypted with it before they go to iCloud, and you'll enter the same passphrase on your other Macs. It never leaves your Macs and can't be recovered, so keep it somewhere safe."
        case .enter: "Your synced settings are encrypted. Enter the sync passphrase you chose on your other Mac."
        case .change: "Choose a new sync passphrase. Your other Macs keep syncing; you'll only need the new one when you set up another Mac."
        case .startOver: "Choose a new sync passphrase. Enter it on your other Macs when they ask."
        }
    }

    private var buttonTitle: String {
        switch mode {
        case .create: "Turn On Encrypted Sync"
        case .enter: "Unlock"
        case .change: "Change Passphrase"
        case .startOver: "Start Over"
        }
    }

    private func reset(to newMode: Mode) {
        mode = newMode
        passphrase = ""
        confirm = ""
        error = nil
        changing = false
    }

    private func submit() {
        guard valid, !working else { return }
        working = true
        error = nil
        let entered = passphrase
        Task {
            defer { working = false }
            do {
                switch mode {
                case .create: try await sync.createPassphrase(entered)
                case .enter: try await sync.enterPassphrase(entered)
                case .change: try await sync.changePassphrase(entered)
                case .startOver: try await sync.createPassphrase(entered, replacing: true)
                }
                reset(to: .change)
            } catch {
                self.error = error.localizedDescription
                if case SettingsSync.SyncError.alreadySetUp = error { reset(to: .enter); self.error = error.localizedDescription }
            }
        }
    }
}

/// `AppPresence` values as observable state for Settings.
@Observable
@MainActor
final class PresenceSettings {
    static let shared = PresenceSettings()

    var showInDock = AppPresence.showInDock {
        didSet {
            AppPresence.showInDock = showInDock
            AppPresence.applyDock(keepInFront: NSApp.keyWindow)
        }
    }

    var showInMenuBar = AppPresence.showInMenuBar {
        didSet { AppPresence.showInMenuBar = showInMenuBar }
    }

    /// Follows choices that arrived from another Mac.
    func reload() {
        if showInDock != AppPresence.showInDock { showInDock = AppPresence.showInDock }
        if showInMenuBar != AppPresence.showInMenuBar { showInMenuBar = AppPresence.showInMenuBar }
        MenuHub.shared.reload()
        // The status item follows the notification, which the setter only posts on a change.
        NotificationCenter.default.post(name: AppPresence.menuBarDidChange, object: nil)
    }
}
