//
//  MacPowerMonitorApp.swift
//  MacPowerMonitor
//
//  Based on WattSec, original work Copyright (c) Ben Beutton, 3/4/25.
//  Licensed under the MIT License.
//
//  Modified by Manas on 3/22/26 — renamed to MacPowerMonitor, added
//  BatteryLifeMonitor with rolling IOKit time-remaining estimate.

import Cocoa
import Combine
import Foundation
import IOKit.ps
import ServiceManagement
import SwiftUI

// MARK: - Main App

@main
struct MacPowerMonitor: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

// MARK: - Enums

enum DetailLevel: Int, CaseIterable {
    case low = 0
    case medium = 1
    case high = 2
}

enum PaceLevel: Int, CaseIterable {
    case fast = 1
    case medium = 3
    case slow = 5
}

enum WidthMode: String, CaseIterable {
    case dynamic
    case fixed
}

enum BatteryLifeDisplay: String, CaseIterable {
    case show
    case hide
}

// MARK: - Default Settings

private struct Defaults {
    static let detailLevel: DetailLevel = .medium
    static let paceLevel: PaceLevel = .fast
    static let widthMode: WidthMode = .dynamic
    static let batteryLifeDisplay: BatteryLifeDisplay = .hide
}

// MARK: - Constants

private struct Constants {
    static let highWattageTimeoutSeconds: TimeInterval = 60.0
    static let highWattageThreshold: Double = 100.0
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: Properties

    private var statusItem: NSStatusItem?
    private var wattageSubscription: AnyCancellable?
    private var batterySubscription: AnyCancellable?

    private var detailLevel: DetailLevel = Defaults.detailLevel
    private var paceLevel: PaceLevel = Defaults.paceLevel
    private var widthMode: WidthMode = Defaults.widthMode
    private var batteryLifeDisplay: BatteryLifeDisplay = Defaults.batteryLifeDisplay
    private var launchAtLogin: Bool = false

    private var widestWidths: [DetailLevel: [Int: CGFloat]] = [:]
    private var highWattageTimestamp: Date?
    private var highWattageTimer: Timer?

    // MARK: Application Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadUserPreferences()
        setupMenuBar()
        calculateWidestWidths()
        bindToPowerMonitor()
        PowerMonitor.shared.fetchWattage()
        checkLaunchAtLoginStatus()
    }

    deinit {
        wattageSubscription?.cancel()
        batterySubscription?.cancel()
        highWattageTimer?.invalidate()
    }

    // MARK: User Preferences

    private func loadUserPreferences() {
        let defaults = UserDefaults.standard
        let currentVersion = 1
        let savedVersion = defaults.integer(forKey: "settingsVersion")

        if savedVersion < currentVersion {
            defaults.set(currentVersion, forKey: "settingsVersion")
            defaults.set(Defaults.detailLevel.rawValue, forKey: "detailLevel")
            defaults.set(Defaults.paceLevel.rawValue, forKey: "paceLevel")
            defaults.set(Defaults.widthMode.rawValue, forKey: "widthMode")
            defaults.set(Defaults.batteryLifeDisplay.rawValue, forKey: "batteryLifeDisplay")
        }

        detailLevel = DetailLevel(rawValue: defaults.integer(forKey: "detailLevel")) ?? Defaults.detailLevel
        paceLevel = PaceLevel(rawValue: defaults.integer(forKey: "paceLevel")) ?? Defaults.paceLevel
        widthMode = WidthMode(rawValue: defaults.string(forKey: "widthMode") ?? Defaults.widthMode.rawValue) ?? Defaults.widthMode
        batteryLifeDisplay = BatteryLifeDisplay(rawValue: defaults.string(forKey: "batteryLifeDisplay") ?? Defaults.batteryLifeDisplay.rawValue) ?? Defaults.batteryLifeDisplay

        PowerMonitor.shared.updatePace(paceLevel)
    }

    // MARK: Widest Width Calculation

    private func calculateWidestWidths() {
        let widestStrings: [DetailLevel: [Int: String]] = [
            .low: [
                3: "20W",
                4: "344W"
            ],
            .medium: [
                5: "44.4W",
                6: "304.4W"
            ],
            .high: [
                6: "30.44W",
                7: "204.44W"
            ]
        ]

        for (level, strings) in widestStrings {
            widestWidths[level] = [:]
            for (charCount, widestString) in strings {
                if let button = statusItem?.button {
                    let width = ceil(estimateTextWidth(widestString, font: button.font ?? .systemFont(ofSize: NSFont.systemFontSize))) + 1
                    widestWidths[level]?[charCount] = width
                }
            }
        }
    }

    // MARK: Menu Setup

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        guard let statusItem = statusItem else {
            print("Failed to create status item. Terminating app.")
            NSApplication.shared.terminate(self)
            return
        }

        if let button = statusItem.button {
            button.action = #selector(showMenu)
            button.target = self
        }

        let menu = NSMenu()
        menu.addItem(createDetailMenuItem())
        menu.addItem(createPaceMenuItem())
        menu.addItem(createWidthModeItem())
        menu.addItem(createBatteryLifeMenuItem())
        menu.addItem(NSMenuItem.separator())
        menu.addItem(createLaunchAtLoginMenuItem())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func createDetailMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Detail", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for level in DetailLevel.allCases {
            let label = String(describing: level).capitalized
            let item = createStyledMenuItem(
                title: label,
                suffix: "\(level.rawValue)",
                action: #selector(changeDetailLevel),
                value: level.rawValue,
                isSelected: level == detailLevel
            )
            submenu.addItem(item)
        }

        menuItem.submenu = submenu
        return menuItem
    }

    private func createPaceMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Pace", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for level in PaceLevel.allCases {
            let label = String(describing: level).capitalized
            let item = createStyledMenuItem(
                title: label,
                suffix: "\(level.rawValue)s",
                action: #selector(changePace),
                value: level.rawValue,
                isSelected: level == paceLevel
            )
            submenu.addItem(item)
        }

        menuItem.submenu = submenu
        return menuItem
    }

    private func createWidthModeItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Width", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for mode in WidthMode.allCases {
            let label = mode == .dynamic ? "Dynamic" : "Fixed"
            let item = NSMenuItem(title: label, action: #selector(changeWidthMode), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.target = self
            item.state = mode == widthMode ? .on : .off
            submenu.addItem(item)
        }

        menuItem.submenu = submenu
        return menuItem
    }

    private func createBatteryLifeMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Battery Life", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for mode in BatteryLifeDisplay.allCases {
            let label = mode == .show ? "Show" : "Hide"
            let item = NSMenuItem(title: label, action: #selector(changeBatteryLifeDisplay), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.target = self
            item.state = mode == batteryLifeDisplay ? .on : .off
            submenu.addItem(item)
        }

        menuItem.submenu = submenu
        return menuItem
    }

    private func createLaunchAtLoginMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem(title: "Launch", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let item = NSMenuItem(title: "at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        item.target = self
        item.state = launchAtLogin ? .on : .off
        submenu.addItem(item)

        menuItem.submenu = submenu
        return menuItem
    }

    // MARK: Menu Actions

    @objc private func changeDetailLevel(sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? Int,
              let newLevel = DetailLevel(rawValue: rawValue) else { return }

        detailLevel = newLevel
        UserDefaults.standard.set(rawValue, forKey: "detailLevel")
        updateWattageDisplay()
        updateMenuStates(sender.menu, selectedValue: rawValue)
    }

    @objc private func changePace(sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? Int,
              let newPace = PaceLevel(rawValue: rawValue) else { return }

        paceLevel = newPace
        UserDefaults.standard.set(rawValue, forKey: "paceLevel")
        PowerMonitor.shared.updatePace(newPace)
        updateMenuStates(sender.menu, selectedValue: rawValue)
    }

    @objc private func changeWidthMode(sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let newMode = WidthMode(rawValue: rawValue) else { return }

        widthMode = newMode
        UserDefaults.standard.set(rawValue, forKey: "widthMode")

        switch newMode {
        case .dynamic:
            statusItem?.length = NSStatusItem.variableLength
            highWattageTimer?.invalidate()
            highWattageTimer = nil
            highWattageTimestamp = nil
        case .fixed:
            if widestWidths.isEmpty {
                calculateWidestWidths()
            }
        }

        updateWattageDisplay()
        updateMenuStates(sender.menu, selectedValue: rawValue)
    }

    @objc private func changeBatteryLifeDisplay(sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let newMode = BatteryLifeDisplay(rawValue: rawValue) else { return }

        batteryLifeDisplay = newMode
        UserDefaults.standard.set(rawValue, forKey: "batteryLifeDisplay")

        if newMode == .show {
            BatteryLifeMonitor.shared.forceUpdate()
        }

        updateWattageDisplay()
        updateMenuStates(sender.menu, selectedValue: rawValue)
    }

    // MARK: Display Updates

    private func updateWattageDisplay() {
        let formatString = detailLevelFormatString()
        guard let button = statusItem?.button else { return }

        let wattage = PowerMonitor.shared.wattage
        var displayText = String(format: formatString, wattage)

        if batteryLifeDisplay == .show {
            if let hours = BatteryLifeMonitor.shared.estimatedHoursRemaining, hours > 0 {
                displayText += "  \(formatHoursRemaining(hours))"
            } else {
                displayText += "  --:--"
            }
        }

        button.title = displayText

        // Only apply fixed-width logic when battery life is hidden
        // (battery suffix makes pre-calculated widths unreliable)
        if widthMode == .fixed && batteryLifeDisplay == .hide {
            updateFixedWidth(for: displayText, wattage: wattage)
        }
    }

    private func formatHoursRemaining(_ hours: Double) -> String {
        let totalMinutes = max(1, Int(hours * 60))
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return String(format: "%dH:%02dM", h, m)
    }

    private func updateFixedWidth(for wattageText: String, wattage: Double) {
        let charCount = wattageText.count
        let isHighWattage = wattage >= Constants.highWattageThreshold

        guard let widthsForLevel = widestWidths[detailLevel],
              !widthsForLevel.isEmpty else {
            return
        }

        let sortedCharCounts = widthsForLevel.keys.sorted()
        let smallestCharCount = sortedCharCounts.first ?? 0
        let largestCharCount = sortedCharCounts.last ?? 0

        if isHighWattage {
            if highWattageTimestamp == nil {
                highWattageTimestamp = Date()
                if let width = widthsForLevel[largestCharCount] {
                    statusItem?.length = width
                }
                highWattageTimer?.invalidate()
                highWattageTimer = nil
            }
        } else {
            let targetCharCount = charCount <= smallestCharCount ? smallestCharCount :
                                 (charCount >= largestCharCount ? largestCharCount : charCount)

            if let timestamp = highWattageTimestamp {
                let timeInHighWattage = Date().timeIntervalSince(timestamp)

                if timeInHighWattage >= Constants.highWattageTimeoutSeconds {
                    highWattageTimestamp = nil
                    if let width = widthsForLevel[targetCharCount] {
                        statusItem?.length = width
                    }
                    highWattageTimer?.invalidate()
                    highWattageTimer = nil
                } else if highWattageTimer == nil {
                    let remainingTime = Constants.highWattageTimeoutSeconds - timeInHighWattage
                    highWattageTimer = Timer.scheduledTimer(withTimeInterval: remainingTime, repeats: false) { [weak self] _ in
                        self?.checkHighWattageTimeout()
                    }
                }
            } else {
                if let width = widthsForLevel[targetCharCount] {
                    statusItem?.length = width
                }
            }
        }
    }

    private func checkHighWattageTimeout() {
        guard let timestamp = highWattageTimestamp else { return }

        let timeInHighWattage = Date().timeIntervalSince(timestamp)
        if timeInHighWattage >= Constants.highWattageTimeoutSeconds && PowerMonitor.shared.wattage < Constants.highWattageThreshold {
            highWattageTimestamp = nil
            updateWattageDisplay()
        }

        highWattageTimer = nil
    }

    // MARK: Helper Methods

    private func createStyledMenuItem(title: String, suffix: String, action: Selector, value: Any, isSelected: Bool) -> NSMenuItem {
        let fullText = "\(title)  \(suffix)"
        let attributedTitle = NSMutableAttributedString(string: fullText)

        let suffixRange = (fullText as NSString).range(of: suffix)
        let smallFont = NSFont.systemFont(ofSize: 11)
        attributedTitle.addAttributes([
            .font: smallFont,
            .foregroundColor: NSColor.darkGray
        ], range: suffixRange)

        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.attributedTitle = attributedTitle
        item.representedObject = value
        item.target = self
        item.state = isSelected ? .on : .off
        return item
    }

    private func detailLevelFormatString() -> String {
        switch detailLevel {
        case .low: return "%.0fW"
        case .medium: return "%.1fW"
        case .high: return "%.2fW"
        }
    }

    private func estimateTextWidth(_ text: String, font: NSFont) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        return (text as NSString).size(withAttributes: attributes).width
    }

    private func updateMenuStates(_ menu: NSMenu?, selectedValue: Any) {
        menu?.items.forEach { item in
            let matches: Bool
            if let a = item.representedObject as? String, let b = selectedValue as? String {
                matches = a == b
            } else if let a = item.representedObject as? Int, let b = selectedValue as? Int {
                matches = a == b
            } else {
                matches = false
            }
            if matches {
                item.state = .on
            } else {
                item.state = .off
            }
        }
    }

    private func bindToPowerMonitor() {
        wattageSubscription = PowerMonitor.shared.$wattage
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.main)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] watts in
                BatteryLifeMonitor.shared.addPowerReading(watts)
                self?.updateWattageDisplay()
            }

        batterySubscription = BatteryLifeMonitor.shared.$estimatedHoursRemaining
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateWattageDisplay()
            }
    }

    // MARK: Menu Actions

    @objc private func showMenu() {
        statusItem?.button?.performClick(nil)
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: Launch at Login

    private func checkLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled

        if let menu = statusItem?.menu {
            for item in menu.items {
                if let submenu = item.submenu,
                   let loginItem = submenu.items.first(where: { $0.action == #selector(toggleLaunchAtLogin) }) {
                    loginItem.state = launchAtLogin ? .on : .off
                    break
                }
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.unregister()
                launchAtLogin = false
            } else {
                try SMAppService.mainApp.register()
                launchAtLogin = true
            }

            if let menu = statusItem?.menu {
                for item in menu.items {
                    if let submenu = item.submenu,
                       let loginItem = submenu.items.first(where: { $0.action == #selector(toggleLaunchAtLogin) }) {
                        loginItem.state = launchAtLogin ? .on : .off
                        break
                    }
                }
            }
        } catch let error as NSError {
            print("Error toggling launch at login: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "Launch at Login Error"
            alert.informativeText = "Could not change launch at login setting: \(error.localizedDescription)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
            checkLaunchAtLoginStatus()
        }
    }
}

// MARK: - Power Monitor

class PowerMonitor: ObservableObject {

    static let shared = PowerMonitor()

    @Published var wattage: Double = 0.0

    private var timer: AnyCancellable?
    private var timerInterval: TimeInterval

    private init() {
        timerInterval = Double(PaceLevel.medium.rawValue)
        setupTimer()
    }

    func updatePace(_ pace: PaceLevel) {
        let newInterval = Double(pace.rawValue)
        guard newInterval != timerInterval else { return }
        timerInterval = newInterval
        setupTimer()
    }

    func fetchWattage() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            let wattageValue = SMC.shared.getValue("PSTR") ?? 0.0
            DispatchQueue.main.async {
                self?.wattage = wattageValue
            }
        }
    }

    private func setupTimer() {
        timer?.cancel()
        timer = Timer.publish(every: timerInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.fetchWattage()
            }
    }
}

// MARK: - Battery Life Monitor

class BatteryLifeMonitor: ObservableObject {

    static let shared = BatteryLifeMonitor()

    @Published var estimatedHoursRemaining: Double? = nil

    // Rolling window of IOPSGetTimeRemainingEstimate() samples (stored in hours).
    // Averaging the OS estimate over many samples produces a stable display value
    // without needing any SMC battery-capacity data, so it works on all Mac models.
    private var samples: [Double] = []
    private let maxSamples = 600
    // Require this many samples before showing anything — prevents a wild first value.
    private let minSamples = 10

    // Slow recalculation timer — keeps the displayed value stable after the first show.
    private var updateTimer: AnyCancellable?
    private let updateInterval: TimeInterval = 300.0

    // IOKit run-loop source that fires the instant AC is plugged or unplugged.
    private var powerSourceNotification: CFRunLoopSource?

    private init() {
        setupTimer()
        setupPowerSourceNotification()
    }

    deinit {
        if let src = powerSourceNotification {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    /// Called on every wattage tick. Piggybacks an OS time-remaining sample.
    func addPowerReading(_ watts: Double) {
        guard watts > 0.1 else { return }

        let secs = IOPSGetTimeRemainingEstimate()
        let hours: Double

        if secs > 0 {
            // Normal case: OS has a live estimate.
            hours = secs / 3600.0
        } else if secs == kIOPSTimeRemainingUnknown {
            // OS hasn't finished calculating yet (common right after unplugging).
            // Fall back to the "Time to Empty" field in the IOKit power source dict,
            // which is available even when the high-level estimate is not.
            guard let minutes = timeToEmptyMinutes(), minutes > 0 else { return }
            hours = Double(minutes) / 60.0
        } else {
            // kIOPSTimeRemainingUnlimited (-2.0): AC power — skip.
            return
        }

        samples.append(hours)
        if samples.count > maxSamples { samples.removeFirst() }

        if samples.count == minSamples {
            updateEstimate()
        }
    }

    /// Reads "Time to Empty" (minutes) directly from the IOKit power source dict.
    private func timeToEmptyMinutes() -> Int? {
        let psInfo = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let psList = IOPSCopyPowerSourcesList(psInfo).takeRetainedValue() as [CFTypeRef]
        for ps in psList {
            guard let desc = IOPSGetPowerSourceDescription(psInfo, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            guard let type = desc[kIOPSTypeKey] as? String, type == kIOPSInternalBatteryType else { continue }
            guard let state = desc[kIOPSPowerSourceStateKey] as? String, state == kIOPSBatteryPowerValue else { continue }
            return desc[kIOPSTimeToEmptyKey] as? Int
        }
        return nil
    }

    /// Trigger an immediate recalculation (e.g. when the user enables the display).
    func forceUpdate() {
        updateEstimate()
    }

    private func setupTimer() {
        updateTimer?.cancel()
        updateTimer = Timer.publish(every: updateInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.updateEstimate() }
    }

    private var lastPowerSourceState: String? = nil

    private func setupPowerSourceNotification() {
        let src = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async {
                BatteryLifeMonitor.shared.handlePowerSourceChange()
            }
        }, nil)
        if let src = src?.takeRetainedValue() {
            powerSourceNotification = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    private func handlePowerSourceChange() {
        let current = powerSourceState()

        // First call at startup: just record the current state, don't treat it
        // as a real transition (nothing to clear, samples may already be building).
        guard let last = lastPowerSourceState else {
            lastPowerSourceState = current
            return
        }

        guard current != last else { return }
        lastPowerSourceState = current
        samples.removeAll()
        estimatedHoursRemaining = nil
    }

    private func powerSourceState() -> String {
        let psInfo = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let psList = IOPSCopyPowerSourcesList(psInfo).takeRetainedValue() as [CFTypeRef]
        for ps in psList {
            guard let desc = IOPSGetPowerSourceDescription(psInfo, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            guard let type = desc[kIOPSTypeKey] as? String, type == kIOPSInternalBatteryType else { continue }
            return desc[kIOPSPowerSourceStateKey] as? String ?? "Unknown"
        }
        return "Unknown"
    }

    private func updateEstimate() {
        guard samples.count >= minSamples else {
            estimatedHoursRemaining = nil
            return
        }
        let avg = samples.reduce(0, +) / Double(samples.count)
        guard avg > 0, avg <= 30 else {
            estimatedHoursRemaining = nil
            return
        }
        estimatedHoursRemaining = avg
    }
}
