import AppKit
import CoreGraphics
import IOKit.ps
import os
import ServiceManagement
import WebKit

private let log = Logger(subsystem: "local.sky.wallpaper", category: "app")

// MARK: - Models

struct City {
    let name: String
    let lat: Double
    let lon: Double
    let tzOffset: Double
    let tzName: String
}

let CITIES: [City] = [
    City(name: "北京", lat: 39.9042, lon: 116.4074, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "上海", lat: 31.2304, lon: 121.4737, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "广州", lat: 23.1291, lon: 113.2644, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "深圳", lat: 22.5431, lon: 114.0579, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "成都", lat: 30.5728, lon: 104.0668, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "杭州", lat: 30.2741, lon: 120.1551, tzOffset: 8, tzName: "Asia/Shanghai"),
    City(name: "香港", lat: 22.3193, lon: 114.1694, tzOffset: 8, tzName: "Asia/Hong_Kong"),
    City(name: "东京", lat: 35.6762, lon: 139.6503, tzOffset: 9, tzName: "Asia/Tokyo"),
    City(name: "新加坡", lat: 1.3521, lon: 103.8198, tzOffset: 8, tzName: "Asia/Singapore"),
    City(name: "伦敦", lat: 51.5074, lon: -0.1278, tzOffset: 0, tzName: "Europe/London"),
    City(name: "纽约", lat: 40.7128, lon: -74.0060, tzOffset: -5, tzName: "America/New_York")
]

struct WeatherData {
    let cloud: Double      // 0..100 %
    let precip: Double     // mm
    let code: Int          // WMO weather code
    let vis: Double        // meters
    let windSpeed: Double  // km/h
    let windDir: Double    // degrees (from)
    let fetchedAt: Date

    var descriptionCN: String {
        switch code {
        case 0: return "晴"
        case 1: return "大部晴"
        case 2: return "多云"
        case 3: return "阴"
        case 45: return "雾"
        case 48: return "冻雾"
        case 51...55: return "毛毛雨"
        case 56...57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66...67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "霰"
        case 80: return "阵雨"
        case 81...82: return "强阵雨"
        case 85...86: return "阵雪"
        case 95: return "雷暴"
        case 96, 99: return "雷暴冰雹"
        default: return cloud > 70 ? "阴" : (cloud > 30 ? "多云" : "晴")
        }
    }

    var jsPayload: String {
        return "window.__weather={cloud:\(cloud/100.0),precip:\(precip),code:\(code),vis:\(vis),windSpeed:\(windSpeed/3.6),windDir:\(windDir)};"
    }
}

final class ScreenHost {
    let displayID: CGDirectDisplayID
    let uuid: String
    var screen: NSScreen
    let window: NSWindow
    let web: WKWebView
    var snapshotToggle = false
    var lastSnapshotURL: URL?

    init(displayID: CGDirectDisplayID, uuid: String, screen: NSScreen, window: NSWindow, web: WKWebView) {
        self.displayID = displayID
        self.uuid = uuid
        self.screen = screen
        self.window = window
        self.web = web
    }
}

// MARK: - Display Helpers (A-8, B-5)

func displayID(of screen: NSScreen) -> CGDirectDisplayID {
    return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
        .map { CGDirectDisplayID($0.uint32Value) } ?? 0
}

func screenUUID(_ screen: NSScreen) -> String {
    let id = displayID(of: screen)
    if id != 0, let cfUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
        return CFUUIDCreateString(nil, cfUUID) as String
    }
    return "\(screen.localizedName)-\(Int(screen.frame.width))x\(Int(screen.frame.height))"
}

func isOnBatteryPower() -> Bool {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let type = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String? else {
        return false
    }
    return type == kIOPSBatteryPowerValue
}

func appSupportDir() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let dir = base.appendingPathComponent("SkyWallpaper", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// MARK: - Settings Window Controller

final class SettingsWindowController: NSWindowController {
    private weak var app: SkyApp?

    private let cityPopup = NSPopUpButton()
    private let scenePopup = NSPopUpButton()
    private let brightnessSlider = NSSlider(value: 1.0, minValue: 0.70, maxValue: 1.30, target: nil, action: nil)
    private let brightnessLabel = NSTextField(labelWithString: "100%")
    private let vignetteSlider = NSSlider(value: 0.15, minValue: 0.0, maxValue: 0.40, target: nil, action: nil)
    private let vignetteLabel = NSTextField(labelWithString: "15%")
    private let fpsPopup = NSPopUpButton()
    private let easterEggsCheck = NSButton(checkboxWithTitle: "开启海洋动态彩蛋（远海航船 / 飞鸟 / 晴夜流星）", target: nil, action: nil)
    private let batterySaveCheck = NSButton(checkboxWithTitle: "电池供电或低电量时自动降帧省电", target: nil, action: nil)
    private let onlyExtCheck = NSButton(checkboxWithTitle: "仅在外接显示器显示", target: nil, action: nil)
    private let weatherCheck = NSButton(checkboxWithTitle: "启用实时天气（Open-Meteo）", target: nil, action: nil)
    private let weatherStatusLabel = NSTextField(labelWithString: "")
    private let syncCheck = NSButton(checkboxWithTitle: "每 10 分钟同步锁屏快照（写系统壁纸）", target: nil, action: nil)
    private let restoreCheck = NSButton(checkboxWithTitle: "退出时恢复原系统壁纸", target: nil, action: nil)
    private let loginCheck = NSButton(checkboxWithTitle: "开机自动启动", target: nil, action: nil)

    private let sceneOptions: [(String, String)] = [
        ("远山海湾 · 孤岛灯塔（默认）", "bay"),
        ("远岸城市 · 跨海大桥", "city"),
        ("极简孤岛 · 海岸孤松", "island"),
        ("纯净海面（无前景）", "none")
    ]

    private let fpsOptions: [(String, Int)] = [
        ("自动省电（推荐）", -1),
        ("15 fps 极省电", 15),
        ("30 fps 均衡", 30),
        ("60 fps 流畅", 60),
        ("120 fps", 120),
        ("跟随屏幕刷新率", 0)
    ]

    init(app: SkyApp) {
        self.app = app
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 485),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "SkyWallpaper 偏好设置"
        win.center()
        win.isReleasedWhenClosed = false
        super.init(window: win)
        buildUI()
        syncFromApp()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        func sectionHeader(_ text: String) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.font = NSFont.boldSystemFont(ofSize: 13)
            return l
        }

        // Location & Visuals
        root.addArrangedSubview(sectionHeader("位置与画面"))

        for c in CITIES { cityPopup.addItem(withTitle: c.name) }
        cityPopup.target = self
        cityPopup.action = #selector(onCityChanged)

        for (title, _) in sceneOptions { scenePopup.addItem(withTitle: title) }
        scenePopup.target = self
        scenePopup.action = #selector(onSceneChanged)

        brightnessSlider.target = self
        brightnessSlider.action = #selector(onBrightnessChanged)
        brightnessSlider.isContinuous = true
        brightnessSlider.widthAnchor.constraint(equalToConstant: 210).isActive = true
        brightnessLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        brightnessLabel.alignment = .right

        vignetteSlider.target = self
        vignetteSlider.action = #selector(onVignetteChanged)
        vignetteSlider.isContinuous = true
        vignetteSlider.widthAnchor.constraint(equalToConstant: 210).isActive = true
        vignetteLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        vignetteLabel.alignment = .right

        for (title, _) in fpsOptions { fpsPopup.addItem(withTitle: title) }
        fpsPopup.target = self
        fpsPopup.action = #selector(onFpsChanged)

        let briRow = NSStackView(views: [brightnessSlider, brightnessLabel])
        briRow.spacing = 8
        let vigRow = NSStackView(views: [vignetteSlider, vignetteLabel])
        vigRow.spacing = 8

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "城市："), cityPopup],
            [NSTextField(labelWithString: "地平线前景："), scenePopup],
            [NSTextField(labelWithString: "整体亮度："), briRow],
            [NSTextField(labelWithString: "边缘暗角："), vigRow],
            [NSTextField(labelWithString: "动画帧率："), fpsPopup]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        root.addArrangedSubview(grid)

        // Display & Power
        let sep1 = NSBox(); sep1.boxType = .separator
        root.addArrangedSubview(sep1)
        sep1.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        root.addArrangedSubview(sectionHeader("显示与系统"))

        easterEggsCheck.target = self; easterEggsCheck.action = #selector(onEasterEggsChanged)
        batterySaveCheck.target = self; batterySaveCheck.action = #selector(onBatterySaveChanged)
        onlyExtCheck.target = self; onlyExtCheck.action = #selector(onOnlyExtChanged)
        weatherCheck.target = self; weatherCheck.action = #selector(onWeatherChanged)
        syncCheck.target = self; syncCheck.action = #selector(onSyncChanged)
        restoreCheck.target = self; restoreCheck.action = #selector(onRestoreChanged)
        loginCheck.target = self; loginCheck.action = #selector(onLoginChanged)

        weatherStatusLabel.font = NSFont.systemFont(ofSize: 11)
        weatherStatusLabel.textColor = .secondaryLabelColor

        root.addArrangedSubview(easterEggsCheck)
        root.addArrangedSubview(batterySaveCheck)
        root.addArrangedSubview(onlyExtCheck)
        root.addArrangedSubview(weatherCheck)
        root.addArrangedSubview(weatherStatusLabel)
        root.addArrangedSubview(syncCheck)
        root.addArrangedSubview(restoreCheck)
        root.addArrangedSubview(loginCheck)

        // Action buttons
        let sep2 = NSBox(); sep2.boxType = .separator
        root.addArrangedSubview(sep2)
        sep2.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let btnRefresh = NSButton(title: "刷新天气", target: self, action: #selector(onRefreshWeather))
        let btnSnap = NSButton(title: "立即更新锁屏", target: self, action: #selector(onUpdateLockScreen))
        let btnSave = NSButton(title: "保存壁纸截图...", target: self, action: #selector(onSaveScreenshot))
        let btnRow = NSStackView(views: [btnRefresh, btnSnap, btnSave])
        btnRow.spacing = 10
        root.addArrangedSubview(btnRow)
    }

    func syncFromApp() {
        guard let app = app else { return }
        cityPopup.selectItem(at: app.cityIndex)
        if let sIdx = sceneOptions.firstIndex(where: { $0.1 == app.horizonScene }) {
            scenePopup.selectItem(at: sIdx)
        }
        brightnessSlider.doubleValue = app.brightness
        brightnessLabel.stringValue = "\(Int(round(app.brightness * 100)))%"
        vignetteSlider.doubleValue = app.vignette
        vignetteLabel.stringValue = "\(Int(round(app.vignette * 100)))%"
        if let idx = fpsOptions.firstIndex(where: { $0.1 == app.waterFps }) {
            fpsPopup.selectItem(at: idx)
        }
        easterEggsCheck.state = app.easterEggs ? .on : .off
        batterySaveCheck.state = app.batteryPowerSave ? .on : .off
        onlyExtCheck.state = app.onlyExternal ? .on : .off
        weatherCheck.state = app.weatherEnabled ? .on : .off
        weatherStatusLabel.stringValue = "当前天气：\(app.weatherMenuSummary())"
        syncCheck.state = app.syncLockScreen ? .on : .off
        restoreCheck.state = app.restoreOnQuit ? .on : .off
        loginCheck.state = app.isLoginEnabled() ? .on : .off
    }

    @objc private func onCityChanged() { app?.applyCity(index: cityPopup.indexOfSelectedItem) }
    @objc private func onSceneChanged() {
        let idx = scenePopup.indexOfSelectedItem
        if idx >= 0 && idx < sceneOptions.count { app?.applyScene(sceneOptions[idx].1) }
    }
    @objc private func onEasterEggsChanged() { app?.applyEasterEggs(easterEggsCheck.state == .on) }
    @objc private func onBrightnessChanged() {
        let v = brightnessSlider.doubleValue
        brightnessLabel.stringValue = "\(Int(round(v * 100)))%"
        app?.applyVisualSettings(brightness: v, vignette: nil)
    }
    @objc private func onVignetteChanged() {
        let v = vignetteSlider.doubleValue
        vignetteLabel.stringValue = "\(Int(round(v * 100)))%"
        app?.applyVisualSettings(brightness: nil, vignette: v)
    }
    @objc private func onFpsChanged() {
        let idx = fpsPopup.indexOfSelectedItem
        if idx >= 0 && idx < fpsOptions.count {
            app?.applyFps(fpsOptions[idx].1)
        }
    }
    @objc private func onBatterySaveChanged() {
        app?.applyBatterySave(batterySaveCheck.state == .on)
    }
    @objc private func onOnlyExtChanged() { app?.applyOnlyExternal(onlyExtCheck.state == .on) }
    @objc private func onWeatherChanged() { app?.applyWeatherEnabled(weatherCheck.state == .on) }
    @objc private func onSyncChanged() { app?.applySyncLockScreen(syncCheck.state == .on) }
    @objc private func onRestoreChanged() { app?.applyRestoreOnQuit(restoreCheck.state == .on) }
    @objc private func onLoginChanged() {
        app?.applyLoginEnabled(loginCheck.state == .on)
        loginCheck.state = (app?.isLoginEnabled() ?? false) ? .on : .off
    }
    @objc private func onRefreshWeather() { app?.fetchWeather(manual: true) }
    @objc private func onUpdateLockScreen() { app?.writeSnapshots(force: true) }
    @objc private func onSaveScreenshot() { app?.saveScreenshotToDesktop() }
}

// MARK: - Main Application Delegate

final class SkyApp: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var hosts: [ScreenHost] = []
    var statusItem: NSStatusItem?
    var settingsWC: SettingsWindowController?

    // Persisted settings
    var cityIndex = 0
    var onlyExternal = false
    var syncLockScreen = true
    var restoreOnQuit = true
    var visible = true
    var waterFps = -1               // -1 = auto power-saving
    var batteryPowerSave = true
    var weatherEnabled = true
    var brightness = 1.0
    var vignette = 0.15
    var horizonScene = "bay"        // bay | city | island | none
    var easterEggs = true

    // Session-only debug/preview overrides (NEVER persisted to UserDefaults — fixes B-9!)
    var previewAt: String? = nil
    var weatherTest: String? = nil

    // Runtime & Power state
    var isPaused = false
    var isScreenLocked = false
    var isSessionInactive = false
    var isSleeping = false
    var powerCheckTimer: Timer?
    var screenDebounceWork: DispatchWorkItem?
    var spaceSyncWork: DispatchWorkItem?
    var activity: NSObjectProtocol?

    // Weather state
    var cachedWeather: WeatherData?
    var weatherError: String?
    var weatherRetryCount = 0
    var weatherTimer: Timer?
    var weatherRetryWork: DispatchWorkItem?
    var weatherTask: URLSessionDataTask?
    var snapshotTimer: Timer?

    // Menu item refs for live state syncing
    var visibleMenuItem: NSMenuItem?
    var weatherStatusMenuItem: NSMenuItem?
    var cityMenuItems: [NSMenuItem] = []
    var sceneMenuItems: [NSMenuItem] = []
    var easterEggsMenuItem: NSMenuItem?
    var fpsMenuItems: [NSMenuItem] = []
    var previewMenuItems: [NSMenuItem] = []
    var weatherTestMenuItems: [NSMenuItem] = []

    let defaults = UserDefaults.standard
    let snapshotQueue = DispatchQueue(label: "local.sky.wallpaper.snapshot", qos: .utility)

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 阻止 App Nap，但去掉 .latencyCritical 以允许 Apple Silicon 进入高效节能状态 (P-4)
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Sky wallpaper rendering"
        )

        loadSettings()
        captureOriginals()
        setupMenu()
        rebuild(force: true)
        scheduleSnapshots()
        if weatherEnabled { startWeather() }
        registerSystemObservers()
        startPowerMonitoring()

        log.info("SkyWallpaper ready pid=\(getpid()) displays=\(NSScreen.screens.count) hosts=\(self.hosts.count)")
    }

    func registerSystemObservers() {
        let nc = NotificationCenter.default
        let wnc = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()

        nc.addObserver(self, selector: #selector(onScreensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(onPowerStateChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)

        wnc.addObserver(self, selector: #selector(onScreensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(onScreensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(onSystemWoke), name: NSWorkspace.didWakeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(onActiveSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wnc.addObserver(self, selector: #selector(onSessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wnc.addObserver(self, selector: #selector(onSessionActivated), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        dnc.addObserver(self, selector: #selector(onScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(onScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    func startPowerMonitoring() {
        powerCheckTimer?.invalidate()
        pushPowerSaveState()
        powerCheckTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.pushPowerSaveState()
            self?.refreshWeatherMenuTitle()
        }
    }

    // MARK: Settings Persistence

    func loadSettings() {
        if let c = defaults.string(forKey: "city"), let i = CITIES.firstIndex(where: { $0.name == c }) {
            cityIndex = i
        }
        onlyExternal = defaults.bool(forKey: "onlyExternal")
        syncLockScreen = defaults.object(forKey: "syncLockScreen") as? Bool ?? true
        restoreOnQuit = defaults.object(forKey: "restoreOnQuit") as? Bool ?? true
        visible = defaults.object(forKey: "visible") as? Bool ?? true
        waterFps = defaults.object(forKey: "waterFps") as? Int ?? -1
        batteryPowerSave = defaults.object(forKey: "batteryPowerSave") as? Bool ?? true
        weatherEnabled = defaults.object(forKey: "weatherEnabled") as? Bool ?? true
        brightness = defaults.object(forKey: "brightness") as? Double ?? 1.0
        vignette = defaults.object(forKey: "vignette") as? Double ?? 0.15
        horizonScene = defaults.string(forKey: "horizonScene") ?? "bay"
        easterEggs = defaults.object(forKey: "easterEggs") as? Bool ?? true

        // 预览时刻与预览天气只在本次运行内有效，清理历史残留 key (B-9)
        previewAt = nil
        weatherTest = nil
        defaults.removeObject(forKey: "previewAt")
        defaults.removeObject(forKey: "weatherTest")
    }

    func saveSettings() {
        defaults.set(CITIES[cityIndex].name, forKey: "city")
        defaults.set(onlyExternal, forKey: "onlyExternal")
        defaults.set(syncLockScreen, forKey: "syncLockScreen")
        defaults.set(restoreOnQuit, forKey: "restoreOnQuit")
        defaults.set(visible, forKey: "visible")
        defaults.set(waterFps, forKey: "waterFps")
        defaults.set(batteryPowerSave, forKey: "batteryPowerSave")
        defaults.set(weatherEnabled, forKey: "weatherEnabled")
        defaults.set(brightness, forKey: "brightness")
        defaults.set(vignette, forKey: "vignette")
        defaults.set(horizonScene, forKey: "horizonScene")
        defaults.set(easterEggs, forKey: "easterEggs")
    }

    // MARK: Original Wallpaper Backup & Restore (B-4, B-5)

    func captureOriginals() {
        let ourDir = appSupportDir().path
        var saved = (defaults.dictionary(forKey: "origWallpapers") as? [String: String]) ?? [:]
        var changed = false
        for s in NSScreen.screens {
            guard let url = NSWorkspace.shared.desktopImageURL(for: s) else { continue }
            // 如果当前系统壁纸不是我们自己的快照，就更新记住的原壁纸 (B-4)
            if !url.path.hasPrefix(ourDir) {
                saved[screenUUID(s)] = url.path
                changed = true
            }
        }
        if changed {
            defaults.set(saved, forKey: "origWallpapers")
        }
    }

    func restoreOriginalsIfNeeded() {
        guard restoreOnQuit,
              let saved = defaults.dictionary(forKey: "origWallpapers") as? [String: String] else { return }
        for s in NSScreen.screens {
            let uuidKey = screenUUID(s)
            let legacyKey = "\(s.localizedName)-\(Int(s.frame.width))x\(Int(s.frame.height))"
            if let path = saved[uuidKey] ?? saved[legacyKey],
               FileManager.default.fileExists(atPath: path) {
                try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: s, options: [:])
            }
        }
    }

    // MARK: Menu Bar UI

    func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "sun.horizon.fill", accessibilityDescription: "SkyWallpaper")
            b.image?.isTemplate = true
        }
        let menu = NSMenu()

        // Weather live summary line
        let wStatus = NSMenuItem(title: "天气：\(weatherMenuSummary())", action: nil, keyEquivalent: "")
        wStatus.isEnabled = false
        menu.addItem(wStatus)
        weatherStatusMenuItem = wStatus

        menu.addItem(NSMenuItem.separator())

        let toggle = NSMenuItem(title: "显示实时天空壁纸", action: #selector(toggleVisible), keyEquivalent: "")
        toggle.target = self
        toggle.state = visible ? .on : .off
        menu.addItem(toggle)
        visibleMenuItem = toggle

        // City submenu
        let cityRoot = NSMenuItem(title: "城市", action: nil, keyEquivalent: "")
        let cityMenu = NSMenu()
        cityMenuItems.removeAll()
        for (i, c) in CITIES.enumerated() {
            let it = NSMenuItem(title: c.name, action: #selector(menuSetCity(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = (i == cityIndex) ? .on : .off
            cityMenu.addItem(it)
            cityMenuItems.append(it)
        }
        cityRoot.submenu = cityMenu
        menu.addItem(cityRoot)

        // Horizon scene submenu
        let sceneRoot = NSMenuItem(title: "地平线前景", action: nil, keyEquivalent: "")
        let sceneMenu = NSMenu()
        sceneMenuItems.removeAll()
        for (title, val) in [
            ("远山海湾 · 孤岛灯塔", "bay"),
            ("远岸城市 · 跨海大桥", "city"),
            ("极简孤岛 · 海岸孤松", "island"),
            ("纯净海面", "none")
        ] {
            let it = NSMenuItem(title: title, action: #selector(menuSetScene(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = val; it.state = (val == horizonScene) ? .on : .off
            sceneMenu.addItem(it)
            sceneMenuItems.append(it)
        }
        sceneRoot.submenu = sceneMenu
        menu.addItem(sceneRoot)

        let eggsItem = NSMenuItem(title: "动态彩蛋（远船 / 飞鸟 / 流星）", action: #selector(menuToggleEasterEggs), keyEquivalent: "")
        eggsItem.target = self
        eggsItem.state = easterEggs ? .on : .off
        menu.addItem(eggsItem)
        easterEggsMenuItem = eggsItem

        let refreshW = NSMenuItem(title: "立即刷新天气", action: #selector(menuRefreshWeather), keyEquivalent: "r")
        refreshW.target = self
        menu.addItem(refreshW)

        let saveShot = NSMenuItem(title: "保存当前壁纸截图...", action: #selector(menuSaveScreenshot), keyEquivalent: "s")
        saveShot.target = self
        menu.addItem(saveShot)

        menu.addItem(NSMenuItem.separator())

        let prefs = NSMenuItem(title: "偏好设置...", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        // Developer / Preview submenu (B-9)
        let devRoot = NSMenuItem(title: "预览与调试", action: nil, keyEquivalent: "")
        let devMenu = NSMenu()

        let previewRoot = NSMenuItem(title: "预览时刻（本次运行）", action: nil, keyEquivalent: "")
        let previewMenu = NSMenu()
        previewMenuItems.removeAll()
        for (title, val) in [
            ("跟随当前时间", nil as String?),
            ("07:00 日出", "7.0"),
            ("12:30 正午", "12.5"),
            ("16:45 日落", "16.75"),
            ("17:20 黄昏", "17.33"),
            ("22:00 星空夜晚", "22.0")
        ] {
            let it = NSMenuItem(title: title, action: #selector(menuSetPreview(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = val; it.state = (val == previewAt) ? .on : .off
            previewMenu.addItem(it)
            previewMenuItems.append(it)
        }
        previewRoot.submenu = previewMenu
        devMenu.addItem(previewRoot)

        let wTestRoot = NSMenuItem(title: "预览天气（本次运行）", action: nil, keyEquivalent: "")
        let wTestMenu = NSMenu()
        weatherTestMenuItems.removeAll()
        for (title, val) in [
            ("跟随实际天气", nil as String?),
            ("晴朗", "cloud=0.08"),
            ("多云", "cloud=0.52"),
            ("阴天", "cloud=0.92"),
            ("小雨", "cloud=0.82&rain=0.28"),
            ("大雨", "cloud=0.92&rain=0.68&wind=7&winddir=260"),
            ("大风暴雨", "cloud=0.96&rain=0.90&wind=13&winddir=270"),
            ("雷暴", "cloud=0.98&rain=0.85&wind=12&winddir=270&thunder=0.9"),
            ("小雪", "cloud=0.82&snow=0.32"),
            ("大雪", "cloud=0.94&snow=0.72"),
            ("大雾", "cloud=0.50&fog=0.78")
        ] {
            let it = NSMenuItem(title: title, action: #selector(menuSetWeatherTest(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = val; it.state = (val == weatherTest) ? .on : .off
            wTestMenu.addItem(it)
            weatherTestMenuItems.append(it)
        }
        wTestRoot.submenu = wTestMenu
        devMenu.addItem(wTestRoot)

        let fpsRoot = NSMenuItem(title: "动画帧率", action: nil, keyEquivalent: "")
        let fpsMenu = NSMenu()
        fpsMenuItems.removeAll()
        for (title, val) in [
            ("自动省电（推荐）", -1),
            ("15 fps 极省电", 15),
            ("30 fps 均衡", 30),
            ("60 fps 流畅", 60),
            ("120 fps", 120),
            ("跟随屏幕", 0)
        ] {
            let it = NSMenuItem(title: title, action: #selector(menuSetFps(_:)), keyEquivalent: "")
            it.target = self; it.tag = val; it.state = (val == waterFps) ? .on : .off
            fpsMenu.addItem(it)
            fpsMenuItems.append(it)
        }
        fpsRoot.submenu = fpsMenu
        devMenu.addItem(fpsRoot)

        devMenu.addItem(NSMenuItem.separator())
        let reloadItem = NSMenuItem(title: "重新加载渲染器", action: #selector(menuForceReload), keyEquivalent: "")
        reloadItem.target = self
        devMenu.addItem(reloadItem)

        devRoot.submenu = devMenu
        menu.addItem(devRoot)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出 SkyWallpaper", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    // MARK: Target Screens & Window Lifecycle (A-8, B-1, B-6)

    func targetScreens() -> [NSScreen] {
        let all = NSScreen.screens
        guard onlyExternal else { return all }
        // 使用 CGDisplayIsBuiltin 准确识别外接屏，不再依赖 origin.x != 0 (A-8)
        let external = all.filter {
            let id = displayID(of: $0)
            return id != 0 && CGDisplayIsBuiltin(id) == 0
        }
        return external.isEmpty ? all : external
    }

    func rebuild(force: Bool) {
        guard visible else {
            teardown()
            return
        }

        let screens = targetScreens()
        let newIDs = screens.map { displayID(of: $0) }
        let oldIDs = hosts.map { $0.displayID }

        // 若目标显示器集合未变且非强制重建，仅平滑调整窗口 frame，避免闪黑 (B-6)
        if !force && !hosts.isEmpty && newIDs == oldIDs {
            for (i, s) in screens.enumerated() {
                hosts[i].screen = s
                if hosts[i].window.frame != s.frame {
                    hosts[i].window.setFrame(s.frame, display: true)
                }
            }
            pushOptionsToAll()
            return
        }

        teardown()
        guard let resourceURL = Bundle.main.resourceURL,
              FileManager.default.fileExists(atPath: resourceURL.appendingPathComponent("sky.html").path) else {
            log.error("Missing bundled sky.html resource")
            return
        }

        let htmlTemplate = (try? String(contentsOf: resourceURL.appendingPathComponent("sky.html"), encoding: .utf8))
            ?? "<html><body style='background:#000'></body></html>"
        let inject = "<script>window.__CFG=\(buildConfigJSON());</script>"
        let html = htmlTemplate.replacingOccurrences(of: "<head>", with: "<head>" + inject)
        let level = Int(CGWindowLevelForKey(.desktopWindow)) + 1

        for screen in screens {
            let cfg = WKWebViewConfiguration()
            let web = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: cfg)
            web.navigationDelegate = self
            web.autoresizingMask = [.width, .height]

            // 关掉 WebKit 遮挡检测，避免桌面层窗口冻结 rAF 与合成
            let occSel = Selector(("_setWindowOcclusionDetectionEnabled:"))
            if web.responds(to: occSel) {
                web.perform(occSel, with: NSNumber(value: false))
            }
            for key in ["hiddenPageDOMTimerThrottlingEnabled", "hiddenPageCSSAnimationSuspensionEnabled"] {
                let sel = Selector(("_set" + key.prefix(1).uppercased() + key.dropFirst() + ":"))
                if web.configuration.preferences.responds(to: sel) {
                    web.configuration.preferences.perform(sel, with: NSNumber(value: false))
                }
            }

            let win = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.level = NSWindow.Level(rawValue: level)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            win.ignoresMouseEvents = true
            win.isOpaque = true
            win.hasShadow = false
            win.backgroundColor = .black
            win.animationBehavior = .none
            win.isReleasedWhenClosed = false
            win.canHide = false
            win.contentView = web
            win.orderFrontRegardless()

            web.loadHTMLString(html, baseURL: resourceURL)
            let host = ScreenHost(
                displayID: displayID(of: screen),
                uuid: screenUUID(screen),
                screen: screen,
                window: win,
                web: web
            )
            hosts.append(host)
        }
    }

    func teardown() {
        for h in hosts {
            h.web.navigationDelegate = nil
            h.web.stopLoading()
            h.window.orderOut(nil)
        }
        hosts.removeAll()
    }

    // WKNavigationDelegate: 页面加载完毕后推缓存天气、省电与暂停状态，避免重建时重复联网 (A-7)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pushWeatherTo(web: webView)
        pushPowerSaveState(to: webView)
        if shouldPauseRendering {
            webView.evaluateJavaScript("window.__setPaused && window.__setPaused(true);", completionHandler: nil)
        }
    }

    // MARK: JS Bridge Helpers

    func buildConfigJSON() -> String {
        let c = CITIES[cityIndex]
        var dict: [String: Any] = [
            "lat": c.lat,
            "lon": c.lon,
            "tz": c.tzOffset,
            "wfps": waterFps,
            "brightness": brightness,
            "vignette": vignette,
            "scene": horizonScene,
            "eggs": easterEggs ? 1 : 0
        ]
        if let at = previewAt { dict["at"] = at }
        if let t = weatherTest {
            for pair in t.split(separator: "&") {
                let kv = pair.split(separator: "=")
                if kv.count == 2, let num = Double(kv[1]) {
                    dict[String(kv[0])] = num
                }
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    func pushOptionsToAll() {
        let c = CITIES[cityIndex]
        var dbg: [String: Any] = [:]
        if let t = weatherTest {
            for pair in t.split(separator: "&") {
                let kv = pair.split(separator: "=")
                if kv.count == 2, let num = Double(kv[1]) { dbg[String(kv[0])] = num }
            }
        }
        var opts: [String: Any] = [
            "lat": c.lat,
            "lon": c.lon,
            "tz": c.tzOffset,
            "wfps": waterFps,
            "brightness": brightness,
            "vignette": vignette,
            "scene": horizonScene,
            "easterEggs": easterEggs,
            "dbg": dbg
        ]
        opts["at"] = previewAt ?? NSNull()
        guard let data = try? JSONSerialization.data(withJSONObject: opts),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.__setOptions && window.__setOptions(\(json));"
        for h in hosts { h.web.evaluateJavaScript(js, completionHandler: nil) }
    }

    var shouldPauseRendering: Bool {
        return !visible || isScreenLocked || isSessionInactive || isSleeping
    }

    func updatePauseState() {
        let wantPause = shouldPauseRendering
        guard wantPause != isPaused else { return }
        isPaused = wantPause
        let js = "window.__setPaused && window.__setPaused(\(wantPause ? "true" : "false"));"
        for h in hosts { h.web.evaluateJavaScript(js, completionHandler: nil) }
        log.info("Renderer pause state -> \(wantPause)")
    }

    func pushPowerSaveState(to targetWeb: WKWebView? = nil) {
        let save = batteryPowerSave && (isOnBatteryPower() || ProcessInfo.processInfo.isLowPowerModeEnabled)
        let js = "window.__setPowerSave && window.__setPowerSave(\(save ? "true" : "false"));"
        if let w = targetWeb {
            w.evaluateJavaScript(js, completionHandler: nil)
        } else {
            for h in hosts { h.web.evaluateJavaScript(js, completionHandler: nil) }
        }
    }

    // MARK: Weather Fetching with Backoff & Error Reporting (B-7, B-8)

    func startWeather() {
        weatherTimer?.invalidate()
        weatherRetryWork?.cancel()
        weatherRetryCount = 0
        fetchWeather(manual: false)
        weatherTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            self?.fetchWeather(manual: false)
        }
    }

    func fetchWeather(manual: Bool) {
        guard weatherEnabled else { return }
        let c = CITIES[cityIndex]
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(c.lat)),
            URLQueryItem(name: "longitude", value: String(c.lon)),
            URLQueryItem(name: "current", value: "cloud_cover,precipitation,weather_code,visibility,wind_speed_10m,wind_direction_10m"),
            URLQueryItem(name: "timezone", value: c.tzName)
        ]
        guard let url = comps.url else { return }
        if manual {
            weatherStatusMenuItem?.title = "天气：正在刷新..."
        }
        weatherTask?.cancel()
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        weatherTask = URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            if let err = err as NSError?, err.code == NSURLErrorCancelled { return }

            let statusOK = (resp as? HTTPURLResponse)?.statusCode == 200
            guard err == nil, statusOK, let data = data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = root["current"] as? [String: Any] else {
                let reason = err?.localizedDescription ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)"
                log.warning("Weather fetch failed: \(reason)")
                DispatchQueue.main.async {
                    self.weatherError = "获取失败"
                    self.refreshWeatherMenuTitle()
                    self.scheduleWeatherRetry()
                }
                return
            }

            let w = WeatherData(
                cloud: (cur["cloud_cover"] as? NSNumber)?.doubleValue ?? 0,
                precip: (cur["precipitation"] as? NSNumber)?.doubleValue ?? 0,
                code: (cur["weather_code"] as? NSNumber)?.intValue ?? 0,
                vis: (cur["visibility"] as? NSNumber)?.doubleValue ?? 20000,
                windSpeed: (cur["wind_speed_10m"] as? NSNumber)?.doubleValue ?? 0,
                windDir: (cur["wind_direction_10m"] as? NSNumber)?.doubleValue ?? 0,
                fetchedAt: Date()
            )
            DispatchQueue.main.async {
                self.cachedWeather = w
                self.weatherError = nil
                self.weatherRetryCount = 0
                self.weatherRetryWork?.cancel()
                self.refreshWeatherMenuTitle()
                for h in self.hosts { self.pushWeatherTo(web: h.web) }
                log.info("Weather updated: \(w.descriptionCN) cloud=\(Int(w.cloud))% code=\(w.code)")
            }
        }
        weatherTask?.resume()
    }

    func scheduleWeatherRetry() {
        guard weatherEnabled else { return }
        weatherRetryWork?.cancel()
        let delays: [TimeInterval] = [30, 60, 180, 600]
        let delay = delays[min(weatherRetryCount, delays.count - 1)]
        weatherRetryCount += 1
        let work = DispatchWorkItem { [weak self] in self?.fetchWeather(manual: false) }
        weatherRetryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func pushWeatherTo(web: WKWebView) {
        if !weatherEnabled {
            web.evaluateJavaScript("window.__weather={cloud:0,precip:0,code:0,vis:20000,windSpeed:2,windDir:250};", completionHandler: nil)
            return
        }
        if let w = cachedWeather {
            web.evaluateJavaScript(w.jsPayload, completionHandler: nil)
        }
    }

    func weatherMenuSummary() -> String {
        if !weatherEnabled { return "已关闭" }
        let city = CITIES[cityIndex].name
        if let w = cachedWeather {
            let mins = Int(Date().timeIntervalSince(w.fetchedAt) / 60)
            let age = mins < 1 ? "刚刚" : "\(mins)分钟前"
            let tail = weatherError != nil ? "（刷新失败，将重试）" : "· \(age)"
            return "\(city) \(w.descriptionCN) · 云量 \(Int(w.cloud))% · 风 \(Int(w.windSpeed))km/h \(tail)"
        }
        return weatherError != nil ? "\(city) 获取失败（将重试）" : "正在获取..."
    }

    func refreshWeatherMenuTitle() {
        weatherStatusMenuItem?.title = "天气：\(weatherMenuSummary())"
        settingsWC?.syncFromApp()
    }

    // MARK: Lock Screen Snapshots & User Screenshot (B-1, B-2, B-3)

    func scheduleSnapshots() {
        snapshotTimer?.invalidate()
        guard syncLockScreen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.writeSnapshots(force: false)
        }
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            self?.writeSnapshots(force: false)
        }
    }

    func syncActiveSpacesWithLatestSnapshot() {
        guard syncLockScreen, visible else { return }
        for host in hosts {
            guard let url = host.lastSnapshotURL,
                  FileManager.default.fileExists(atPath: url.path),
                  let screen = NSScreen.screens.first(where: { displayID(of: $0) == host.displayID }) else { continue }
            let cur = NSWorkspace.shared.desktopImageURL(for: screen)
            if cur?.path != url.path {
                do {
                    try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
                    log.info("Synced newly active Space wallpaper for display \(host.uuid)")
                } catch {
                    log.warning("Space wallpaper sync failed: \(error.localizedDescription)")
                }
            }
        }
    }

    func writeSnapshots(force: Bool, completion: (() -> Void)? = nil) {
        guard (syncLockScreen || force), !hosts.isEmpty else {
            completion?()
            return
        }
        let group = DispatchGroup()
        let dir = appSupportDir()

        for host in hosts {
            guard host.web.window != nil else { continue }
            group.enter()
            let config = WKSnapshotConfiguration()
            config.rect = host.web.bounds
            // 保持与屏幕点尺寸一致的轻量快照，使用原生 WKWebView.takeSnapshot 捕获完整合成画面 (B-3)
            host.web.takeSnapshot(with: config) { [weak self] image, err in
                guard let self = self, err == nil, let img = image else {
                    group.leave()
                    return
                }
                host.snapshotToggle.toggle()
                let tag = host.snapshotToggle ? "a" : "b"
                let oldTag = host.snapshotToggle ? "b" : "a"
                let newURL = dir.appendingPathComponent("snapshot-\(host.uuid)-\(tag).jpg")
                let oldURL = dir.appendingPathComponent("snapshot-\(host.uuid)-\(oldTag).jpg")
                let targetDisplayID = host.displayID

                self.snapshotQueue.async {
                    if let tiff = img.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff),
                       let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) {
                        try? jpg.write(to: newURL, options: .atomic)
                        try? FileManager.default.removeItem(at: oldURL)
                        DispatchQueue.main.async {
                            host.lastSnapshotURL = newURL
                            if let screen = NSScreen.screens.first(where: { displayID(of: $0) == targetDisplayID }) {
                                do {
                                    try NSWorkspace.shared.setDesktopImageURL(newURL, for: screen, options: [:])
                                } catch {
                                    log.warning("setDesktopImageURL failed for \(host.uuid): \(error.localizedDescription)")
                                }
                            }
                            group.leave()
                        }
                    } else {
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) { completion?() }
    }

    func saveScreenshotToDesktop() {
        guard let host = hosts.first(where: { $0.screen == NSScreen.main }) ?? hosts.first else { return }
        let config = WKSnapshotConfiguration()
        config.rect = host.web.bounds
        host.web.takeSnapshot(with: config) { [weak self] image, err in
            guard let self = self, err == nil, let img = image else { return }
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd-HHmmss"
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
            let url = desktop.appendingPathComponent("SkyWallpaper-\(fmt.string(from: Date())).png")
            self.snapshotQueue.async {
                if let tiff = img.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: url, options: .atomic)
                    DispatchQueue.main.async {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
        }
    }

    // MARK: System Event Handlers (B-6, P-3)

    @objc func onScreensChanged() {
        screenDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.isSleeping = false
            self.captureOriginals()
            self.rebuild(force: false)
            self.updatePauseState()
        }
        screenDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    @objc func onScreensSlept() {
        // 仅暂停渲染循环，不销毁窗口（避免合盖保留外接屏时黑屏）(P-3)
        isSleeping = true
        updatePauseState()
    }

    @objc func onScreensWoke() {
        isSleeping = false
        updatePauseState()
        rebuild(force: false)
    }

    @objc func onSystemWoke() {
        isSleeping = false
        isScreenLocked = false
        updatePauseState()
        if weatherEnabled {
            let stale = cachedWeather.map { Date().timeIntervalSince($0.fetchedAt) > 300 } ?? true
            if stale { fetchWeather(manual: false) }
        }
    }

    @objc func onActiveSpaceChanged() {
        // 切换桌面空间或从全屏 App 返回桌面时，若该 Space 之前未激活导致错过快照同步，立即补同步最新快照
        spaceSyncWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.syncActiveSpacesWithLatestSnapshot()
        }
        spaceSyncWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc func onScreenLocked() {
        isScreenLocked = true
        updatePauseState()
    }

    @objc func onScreenUnlocked() {
        isScreenLocked = false
        updatePauseState()
    }

    @objc func onSessionResigned() {
        isSessionInactive = true
        updatePauseState()
    }

    @objc func onSessionActivated() {
        isSessionInactive = false
        updatePauseState()
    }

    @objc func onPowerStateChanged() {
        pushPowerSaveState()
    }

    // MARK: Settings Actions

    func isLoginEnabled() -> Bool { SMAppService.mainApp.status == .enabled }

    func applyLoginEnabled(_ enable: Bool) {
        do {
            if enable { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            let a = NSAlert()
            a.messageText = "无法更改开机自启"
            a.informativeText = "\(error.localizedDescription)\n\n提示：请确认 SkyWallpaper.app 位于「应用程序」文件夹中。"
            a.runModal()
        }
    }

    func applyCity(index: Int) {
        guard index >= 0 && index < CITIES.count else { return }
        cityIndex = index
        for (i, it) in cityMenuItems.enumerated() { it.state = (i == index) ? .on : .off }
        saveSettings()
        pushOptionsToAll()
        if weatherEnabled { startWeather() }
        settingsWC?.syncFromApp()
    }

    func applyScene(_ scene: String) {
        horizonScene = scene
        for it in sceneMenuItems { it.state = ((it.representedObject as? String) == scene) ? .on : .off }
        saveSettings()
        pushOptionsToAll()
        settingsWC?.syncFromApp()
    }

    func applyEasterEggs(_ enabled: Bool) {
        easterEggs = enabled
        easterEggsMenuItem?.state = enabled ? .on : .off
        saveSettings()
        pushOptionsToAll()
        settingsWC?.syncFromApp()
    }

    func applyVisualSettings(brightness: Double?, vignette: Double?) {
        if let b = brightness { self.brightness = b }
        if let v = vignette { self.vignette = v }
        saveSettings()
        pushOptionsToAll()
    }

    func applyFps(_ val: Int) {
        waterFps = val
        for it in fpsMenuItems { it.state = (it.tag == val) ? .on : .off }
        saveSettings()
        pushOptionsToAll()
        settingsWC?.syncFromApp()
    }

    func applyBatterySave(_ enabled: Bool) {
        batteryPowerSave = enabled
        saveSettings()
        pushPowerSaveState()
    }

    func applyOnlyExternal(_ enabled: Bool) {
        onlyExternal = enabled
        saveSettings()
        rebuild(force: false)
    }

    func applyWeatherEnabled(_ enabled: Bool) {
        weatherEnabled = enabled
        saveSettings()
        if enabled {
            startWeather()
        } else {
            weatherTimer?.invalidate()
            weatherRetryWork?.cancel()
            weatherTask?.cancel()
            for h in hosts { pushWeatherTo(web: h.web) }
        }
        refreshWeatherMenuTitle()
    }

    func applySyncLockScreen(_ enabled: Bool) {
        syncLockScreen = enabled
        saveSettings()
        if enabled { scheduleSnapshots() } else { snapshotTimer?.invalidate() }
    }

    func applyRestoreOnQuit(_ enabled: Bool) {
        restoreOnQuit = enabled
        saveSettings()
    }

    // MARK: Menu Callbacks

    @objc func toggleVisible() {
        visible.toggle()
        visibleMenuItem?.state = visible ? .on : .off
        saveSettings()
        visible ? rebuild(force: true) : teardown()
    }

    @objc func menuSetCity(_ sender: NSMenuItem) { applyCity(index: sender.tag) }
    @objc func menuSetScene(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? String { applyScene(s) }
    }
    @objc func menuToggleEasterEggs() { applyEasterEggs(!easterEggs) }
    @objc func menuRefreshWeather() { fetchWeather(manual: true) }
    @objc func menuSaveScreenshot() { saveScreenshotToDesktop() }
    @objc func menuSetFps(_ sender: NSMenuItem) { applyFps(sender.tag) }
    @objc func menuForceReload() { rebuild(force: true) }

    @objc func menuSetPreview(_ sender: NSMenuItem) {
        previewAt = sender.representedObject as? String
        for it in previewMenuItems { it.state = (it === sender) ? .on : .off }
        pushOptionsToAll()
    }

    @objc func menuSetWeatherTest(_ sender: NSMenuItem) {
        weatherTest = sender.representedObject as? String
        for it in weatherTestMenuItems { it.state = (it === sender) ? .on : .off }
        pushOptionsToAll()
    }

    @objc func openSettings() {
        if settingsWC == nil { settingsWC = SettingsWindowController(app: self) }
        settingsWC?.syncFromApp()
        NSApp.activate(ignoringOtherApps: true)
        settingsWC?.showWindow(nil)
        settingsWC?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: Non-Blocking Clean Termination (Fixes A-6 deadlock!)

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        snapshotTimer?.invalidate()
        weatherTimer?.invalidate()
        powerCheckTimer?.invalidate()

        // 如果开启了“退出恢复原壁纸”，不需要再写快照，直接恢复并立即退出
        if restoreOnQuit {
            restoreOriginalsIfNeeded()
            return .terminateNow
        }

        // 若不恢复原壁纸且开启了锁屏同步，异步补一张最新快照再退出（绝不阻塞主线程！）
        if syncLockScreen && !hosts.isEmpty {
            var replied = false
            let finish = {
                guard !replied else { return }
                replied = true
                sender.reply(toApplicationShouldTerminate: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { finish() }
            writeSnapshots(force: true) { finish() }
            return .terminateLater
        }
        return .terminateNow
    }
}

let app = NSApplication.shared
let delegate = SkyApp()
app.delegate = delegate
app.run()
