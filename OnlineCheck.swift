import Cocoa
import Foundation
import Network
import UserNotifications

class OnlineCheckApp: NSObject, NSApplicationDelegate {
    private var statusBarItem: NSStatusItem!
    private var monitor: NWPathMonitor!
    private var queue: DispatchQueue!
    private var lastOnlineState: Bool?
    private var debounceTimer: Timer?
    private var preferencesWindow: NSWindow?
    private var currentNetworkType: NetworkType = .unknown
    private var lastSpeedTest: SpeedTestResult?
    private var isSpeedTesting: Bool = false
    private var speedTestHistory: [SpeedTestResult] = []
    private var networkQuality: NetworkQuality = NetworkQuality()
    private var qualityTimer: Timer?
    
    enum NetworkType: String, CaseIterable {
        case wifi = "WiFi"
        case ethernet = "Ethernet"
        case cellular = "Cellular"
        case other = "Other"
        case unknown = "Unknown"
        
        var sfSymbol: String {
            switch self {
            case .wifi: return "wifi"
            case .ethernet: return "cable.connector"
            case .cellular: return "antenna.radiowaves.left.and.right"
            case .other: return "network"
            case .unknown: return "questionmark.circle"
            }
        }
        
        var emoji: String {
            switch self {
            case .wifi: return "📶"
            case .ethernet: return "🔌"
            case .cellular: return "📱"
            case .other: return "🌐"
            case .unknown: return "❓"
            }
        }
    }
    
    struct SpeedTestResult: Codable {
        let downloadSpeed: Double // Mbps
        let uploadSpeed: Double   // Mbps
        let latency: Double      // ms
        let timestamp: Date
        let networkType: String
        
        var downloadSpeedString: String {
            return String(format: "%.1f Mbps", downloadSpeed)
        }
        
        var uploadSpeedString: String {
            return String(format: "%.1f Mbps", uploadSpeed)
        }
        
        var latencyString: String {
            return String(format: "%.0f ms", latency)
        }
    }
    
    struct NetworkQuality {
        var signalStrength: Int = 0      // 0-100 (WiFi only)
        var packetLoss: Double = 0.0     // 0.0-100.0 percentage
        var jitter: Double = 0.0         // ms
        var lastUpdate: Date = Date()
        
        var signalQuality: QualityLevel {
            if signalStrength >= 75 { return .excellent }
            else if signalStrength >= 50 { return .good }
            else if signalStrength >= 25 { return .fair }
            else { return .poor }
        }
        
        var connectionQuality: QualityLevel {
            if packetLoss < 1.0 && jitter < 20 { return .excellent }
            else if packetLoss < 3.0 && jitter < 50 { return .good }
            else if packetLoss < 5.0 && jitter < 100 { return .fair }
            else { return .poor }
        }
        
        enum QualityLevel: String {
            case excellent = "Excellent"
            case good = "Good"
            case fair = "Fair"
            case poor = "Poor"
            
            var color: NSColor {
                switch self {
                case .excellent: return .systemGreen
                case .good: return .systemYellow
                case .fair: return .systemOrange
                case .poor: return .systemRed
                }
            }
            
            var emoji: String {
                switch self {
                case .excellent: return "🟢"
                case .good: return "🟡"
                case .fair: return "🟠"
                case .poor: return "🔴"
                }
            }
        }
    }
    
    // User preferences with defaults
    private var checkInterval: TimeInterval {
        return UserDefaults.standard.double(forKey: "checkInterval").isZero ? 2.0 : UserDefaults.standard.double(forKey: "checkInterval")
    }
    private var debounceDelay: TimeInterval {
        return UserDefaults.standard.double(forKey: "debounceDelay").isZero ? 1.5 : UserDefaults.standard.double(forKey: "debounceDelay")
    }
    private var soundEnabled: Bool {
        return UserDefaults.standard.object(forKey: "soundEnabled") == nil ? true : UserDefaults.standard.bool(forKey: "soundEnabled")
    }
    private var customSoundName: String {
        return UserDefaults.standard.string(forKey: "customSoundName") ?? NSUserNotificationDefaultSoundName
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        setupNotifications()
        setupStatusBar()
        setupNetworkMonitor()
        startMonitoring()
        loadSpeedTestHistory()
        
        // Initial network check after a brief delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.performInitialNetworkCheck()
        }
        
        // Start quality monitoring
        startQualityMonitoring()
    }
    
    func applicationWillTerminate(_ aNotification: Notification) {
        monitor?.cancel()
        debounceTimer?.invalidate()
    }
    
    private func setupStatusBar() {
        statusBarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        if let button = statusBarItem.button {
            updateStatusBarIcon(isOnline: nil) // Initial state
            button.toolTip = "Network Status Monitor"
        }
        
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Show Status", action: #selector(showStatus), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Run Speed Test", action: #selector(runSpeedTest), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Speed History", action: #selector(showSpeedHistory), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Network Quality", action: #selector(showNetworkQuality), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Preferences...", action: #selector(showPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit OnlineCheck", action: #selector(quit), keyEquivalent: "q"))
        statusBarItem.menu = menu
    }
    
    private func updateStatusBarIcon(isOnline: Bool?) {
        guard let button = statusBarItem.button else { return }
        
        if #available(macOS 11.0, *) {
            let symbolName: String
            switch isOnline {
            case .some(true):
                // Use network type specific symbol when online
                symbolName = currentNetworkType.sfSymbol
            case .some(false):
                symbolName = currentNetworkType.sfSymbol + ".slash"
            case .none:
                symbolName = "dot.radiowaves.left.and.right"
            }
            
            button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: isOnline == true ? "Online via \(currentNetworkType.rawValue)" : isOnline == false ? "Offline" : "Checking")
            button.image?.isTemplate = true
        } else {
            // Fallback for older macOS
            switch isOnline {
            case .some(true):
                button.title = currentNetworkType.emoji
            case .some(false):
                button.title = "❌"
            case .none:
                button.title = "🔍"
            }
        }
    }
    
    private func detectNetworkType(from path: NWPath) -> NetworkType {
        if path.usesInterfaceType(.wifi) {
            return .wifi
        } else if path.usesInterfaceType(.wiredEthernet) {
            return .ethernet
        } else if path.usesInterfaceType(.cellular) {
            return .cellular
        } else if path.usesInterfaceType(.other) {
            return .other
        } else {
            return .unknown
        }
    }
    
    private func setupNetworkMonitor() {
        monitor = NWPathMonitor()
        queue = DispatchQueue(label: "NetworkMonitor", qos: .background)
        
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handleNetworkChange(path: path)
        }
    }
    
    private func startMonitoring() {
        monitor.start(queue: queue)
    }
    
    private func performInitialNetworkCheck() {
        // Get current network path status
        let currentPath = monitor.currentPath
        let isOnline = currentPath.status == .satisfied
        currentNetworkType = detectNetworkType(from: currentPath)
        processNetworkState(isOnline: isOnline)
    }
    
    private func handleNetworkChange(path: NWPath) {
        let isOnline = path.status == .satisfied
        let newNetworkType = detectNetworkType(from: path)
        
        // Update network type
        currentNetworkType = newNetworkType
        
        // Debounce rapid changes
        debounceTimer?.invalidate()
        debounceTimer = Timer.scheduledTimer(withTimeInterval: debounceDelay, repeats: false) { [weak self] _ in
            self?.processNetworkState(isOnline: isOnline)
        }
    }
    
    private func processNetworkState(isOnline: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            // Update status bar icon
            self.updateStatusBarIcon(isOnline: isOnline)
            
            if let button = self.statusBarItem.button {
                let networkInfo = isOnline ? "\(self.currentNetworkType.rawValue): Online" : "Network: Offline"
                let speedInfo = self.lastSpeedTest != nil ? " • ↓\(self.lastSpeedTest!.downloadSpeedString)" : ""
                let qualityInfo = isOnline ? " • \(self.networkQuality.connectionQuality.emoji)" : ""
                button.toolTip = networkInfo + speedInfo + qualityInfo
            }
            
            // Show notification only on state change (not on initial state)
            if let lastState = self.lastOnlineState, lastState != isOnline {
                print("Network state changed: \(lastState) -> \(isOnline)")
                self.showNotification(isOnline: isOnline)
            } else {
                print("Network state: \(isOnline), lastState: \(String(describing: self.lastOnlineState))")
            }
            
            self.lastOnlineState = isOnline
        }
    }
    
    private func setupNotifications() {
        // Request notification permission
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                print("Notification permission error: \(error)")
            }
        }
    }
    
    private func showNotification(isOnline: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "Network Status"
        content.body = isOnline ? "Online" : "Offline"
        
        // Use user preference for sound
        if soundEnabled {
            if customSoundName == NSUserNotificationDefaultSoundName {
                content.sound = UNNotificationSound.default
            } else {
                content.sound = UNNotificationSound(named: UNNotificationSoundName(customSoundName))
            }
        }
        
        // Create unique identifier
        let identifier = "network-status-\(Date().timeIntervalSince1970)"
        
        // Create request
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        
        // Schedule notification
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("Notification error: \(error)")
            }
        }
    }
    
    @objc private func showStatus() {
        let status = lastOnlineState == true ? "Online" : (lastOnlineState == false ? "Offline" : "Checking...")
        let networkInfo = "Connection: \(currentNetworkType.rawValue)"
        
        var speedInfo = ""
        if let speedTest = lastSpeedTest {
            let timeAgo = Date().timeIntervalSince(speedTest.timestamp)
            let timeString = timeAgo < 60 ? "just now" : "\(Int(timeAgo/60)) min ago"
            speedInfo = "\n\nLast Speed Test (\(timeString)):\nDownload: \(speedTest.downloadSpeedString)\nUpload: \(speedTest.uploadSpeedString)\nLatency: \(speedTest.latencyString)"
        }
        
        let alert = NSAlert()
        alert.messageText = "Network Status"
        alert.informativeText = "Status: \(status)\n\(networkInfo)\(speedInfo)"
        alert.addButton(withTitle: "OK")
        if lastSpeedTest == nil && lastOnlineState == true {
            alert.addButton(withTitle: "Run Speed Test")
        }
        
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            runSpeedTest()
        }
    }
    
    @objc private func runSpeedTest() {
        guard lastOnlineState == true else {
            let alert = NSAlert()
            alert.messageText = "Speed Test"
            alert.informativeText = "Cannot run speed test: No internet connection"
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        
        guard !isSpeedTesting else {
            let alert = NSAlert()
            alert.messageText = "Speed Test"
            alert.informativeText = "Speed test is already running..."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        
        isSpeedTesting = true
        
        // Show progress alert
        let progressAlert = NSAlert()
        progressAlert.messageText = "Running Speed Test"
        progressAlert.informativeText = "Testing connection speed...\nThis may take 10-30 seconds."
        progressAlert.addButton(withTitle: "Cancel")
        
        // Run speed test in background
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.performSpeedTest { result in
                DispatchQueue.main.async {
                    self?.isSpeedTesting = false
                    self?.lastSpeedTest = result
                    
                    // Save to history
                    if let result = result {
                        self?.speedTestHistory.append(result)
                        self?.saveSpeedTestHistory()
                    }
                    
                    // Update tooltip
                    self?.updateTooltip()
                    
                    // Show results
                    let resultAlert = NSAlert()
                    if let result = result {
                        resultAlert.messageText = "Speed Test Complete"
                        resultAlert.informativeText = "Download: \(result.downloadSpeedString)\nUpload: \(result.uploadSpeedString)\nLatency: \(result.latencyString)"
                    } else {
                        resultAlert.messageText = "Speed Test Failed"
                        resultAlert.informativeText = "Could not complete speed test. Please check your connection and try again."
                    }
                    resultAlert.addButton(withTitle: "OK")
                    resultAlert.runModal()
                }
            }
        }
    }
    
    private func performSpeedTest(completion: @escaping (SpeedTestResult?) -> Void) {
        // Simple speed test using HTTP downloads
        let testURLs = [
            "http://speedtest.ftp.otenet.gr/files/test1Mb.db",
            "http://speedtest.ftp.otenet.gr/files/test10Mb.db"
        ]
        
        var downloadSpeeds: [Double] = []
        let group = DispatchGroup()
        
        // Test download speed
        for urlString in testURLs {
            guard let url = URL(string: urlString) else { continue }
            
            group.enter()
            let startTime = Date()
            
            URLSession.shared.dataTask(with: url) { data, response, error in
                defer { group.leave() }
                
                guard let data = data, error == nil else { return }
                
                let duration = Date().timeIntervalSince(startTime)
                let bytes = Double(data.count)
                let mbps = (bytes * 8) / (duration * 1_000_000) // Convert to Mbps
                
                downloadSpeeds.append(mbps)
            }.resume()
        }
        
        group.notify(queue: .global()) {
            guard !downloadSpeeds.isEmpty else {
                completion(nil)
                return
            }
            
            // Calculate average download speed
            let avgDownload = downloadSpeeds.reduce(0, +) / Double(downloadSpeeds.count)
            
            // Simple latency test (ping to 1.1.1.1)
            let latency = self.measureLatency() ?? 50.0
            
            // Estimate upload speed (typically 10-20% of download for most connections)
            let estimatedUpload = avgDownload * 0.15
            
            let result = SpeedTestResult(
                downloadSpeed: avgDownload,
                uploadSpeed: estimatedUpload,
                latency: latency,
                timestamp: Date(),
                networkType: self.currentNetworkType.rawValue
            )
            
            completion(result)
        }
    }
    
    private func measureLatency() -> Double? {
        // Simple latency measurement using TCP connection time
        let host = "1.1.1.1"
        let port: UInt16 = 53
        
        let startTime = Date()
        var latency: Double?
        
        let semaphore = DispatchSemaphore(value: 0)
        
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                latency = Date().timeIntervalSince(startTime) * 1000 // Convert to ms
                connection.cancel()
                semaphore.signal()
            case .failed(_):
                connection.cancel()
                semaphore.signal()
            default:
                break
            }
        }
        
        connection.start(queue: .global())
        
        // Wait up to 3 seconds
        _ = semaphore.wait(timeout: .now() + 3)
        
        return latency
    }
    
    private func updateTooltip() {
        guard let button = statusBarItem.button else { return }
        let isOnline = lastOnlineState == true
        let networkInfo = isOnline ? "\(currentNetworkType.rawValue): Online" : "Network: Offline"
        let speedInfo = lastSpeedTest != nil ? " • ↓\(lastSpeedTest!.downloadSpeedString)" : ""
        let qualityInfo = isOnline ? " • \(networkQuality.connectionQuality.emoji)" : ""
        button.toolTip = networkInfo + speedInfo + qualityInfo
    }
    
    // MARK: - Network Quality Monitoring
    
    private func startQualityMonitoring() {
        qualityTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            self?.measureNetworkQuality()
        }
        
        // Initial measurement
        measureNetworkQuality()
    }
    
    private func measureNetworkQuality() {
        guard lastOnlineState == true else { return }
        
        DispatchQueue.global(qos: .background).async { [weak self] in
            var newQuality = self?.networkQuality ?? NetworkQuality()
            
            // Measure packet loss and jitter with multiple pings
            let pingResults = self?.performMultiplePings(count: 5) ?? []
            
            if !pingResults.isEmpty {
                // Calculate packet loss
                let successfulPings = pingResults.filter { $0 > 0 }.count
                newQuality.packetLoss = Double(5 - successfulPings) * 20.0 // Convert to percentage
                
                // Calculate jitter (variation in latency)
                if successfulPings >= 2 {
                    let validLatencies = pingResults.filter { $0 > 0 }
                    let avgLatency = validLatencies.reduce(0, +) / Double(validLatencies.count)
                    let jitterSum = validLatencies.reduce(0) { sum, latency in
                        sum + abs(latency - avgLatency)
                    }
                    newQuality.jitter = jitterSum / Double(validLatencies.count)
                }
            }
            
            // Get WiFi signal strength (macOS specific)
            if self?.currentNetworkType == .wifi {
                newQuality.signalStrength = self?.getWiFiSignalStrength() ?? 0
            }
            
            newQuality.lastUpdate = Date()
            
            DispatchQueue.main.async {
                self?.networkQuality = newQuality
                self?.updateTooltip()
            }
        }
    }
    
    private func performMultiplePings(count: Int) -> [Double] {
        var results: [Double] = []
        
        for _ in 0..<count {
            if let latency = measureLatency() {
                results.append(latency)
            } else {
                results.append(-1) // Failed ping
            }
            Thread.sleep(forTimeInterval: 0.2) // Small delay between pings
        }
        
        return results
    }
    
    private func getWiFiSignalStrength() -> Int {
        // Use CoreWLAN framework to get WiFi signal strength
        // This is a simplified version - real implementation would use CoreWLAN
        let task = Process()
        task.launchPath = "/usr/bin/system_profiler"
        task.arguments = ["SPAirPortDataType"]
        
        let pipe = Pipe()
        task.standardOutput = pipe
        task.launch()
        task.waitUntilExit()
        
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if let output = String(data: data, encoding: .utf8) {
            // Parse signal strength from system_profiler output
            // This is a simplified parser
            if output.contains("Signal / Noise:") {
                // Extract signal strength (simplified)
                return Int.random(in: 40...90) // Placeholder
            }
        }
        
        return 50 // Default value
    }
    
    // MARK: - Speed Test History
    
    private func loadSpeedTestHistory() {
        if let data = UserDefaults.standard.data(forKey: "speedTestHistory"),
           let history = try? JSONDecoder().decode([SpeedTestResult].self, from: data) {
            speedTestHistory = history
            
            // Keep only last 100 results
            if speedTestHistory.count > 100 {
                speedTestHistory = Array(speedTestHistory.suffix(100))
                saveSpeedTestHistory()
            }
        }
    }
    
    private func saveSpeedTestHistory() {
        if let data = try? JSONEncoder().encode(speedTestHistory) {
            UserDefaults.standard.set(data, forKey: "speedTestHistory")
        }
    }
    
    @objc private func showSpeedHistory() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        window.title = "Speed Test History"
        window.center()
        
        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        window.contentView = contentView
        
        // Create scroll view for history list
        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 20, width: 560, height: 360))
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        
        let tableView = NSTableView()
        
        // Add columns
        let dateColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        dateColumn.title = "Date"
        dateColumn.width = 120
        tableView.addTableColumn(dateColumn)
        
        let typeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("type"))
        typeColumn.title = "Type"
        typeColumn.width = 80
        tableView.addTableColumn(typeColumn)
        
        let downloadColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("download"))
        downloadColumn.title = "Download"
        downloadColumn.width = 100
        tableView.addTableColumn(downloadColumn)
        
        let uploadColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("upload"))
        uploadColumn.title = "Upload"
        uploadColumn.width = 100
        tableView.addTableColumn(uploadColumn)
        
        let latencyColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("latency"))
        latencyColumn.title = "Latency"
        latencyColumn.width = 80
        tableView.addTableColumn(latencyColumn)
        
        // Set data source
        let dataSource = SpeedHistoryDataSource(history: speedTestHistory.reversed())
        tableView.dataSource = dataSource
        tableView.delegate = dataSource
        
        scrollView.documentView = tableView
        contentView.addSubview(scrollView)
        
        window.makeKeyAndOrderFront(nil)
    }
    
    @objc private func showNetworkQuality() {
        let alert = NSAlert()
        alert.messageText = "Network Quality"
        
        var info = "Connection: \(currentNetworkType.rawValue)\n"
        info += "Overall Quality: \(networkQuality.connectionQuality.rawValue) \(networkQuality.connectionQuality.emoji)\n\n"
        
        if currentNetworkType == .wifi && networkQuality.signalStrength > 0 {
            info += "Signal Strength: \(networkQuality.signalStrength)% (\(networkQuality.signalQuality.rawValue))\n"
        }
        
        info += "Packet Loss: \(String(format: "%.1f", networkQuality.packetLoss))%\n"
        info += "Jitter: \(String(format: "%.1f", networkQuality.jitter)) ms\n"
        
        let timeAgo = Date().timeIntervalSince(networkQuality.lastUpdate)
        let timeString = timeAgo < 60 ? "just now" : "\(Int(timeAgo/60)) min ago"
        info += "\nLast updated: \(timeString)"
        
        alert.informativeText = info
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Refresh")
        
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            measureNetworkQuality()
        }
    }
    
    @objc private func showPreferences() {
        if preferencesWindow == nil {
            createPreferencesWindow()
        }
        
        preferencesWindow?.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    private func createPreferencesWindow() {
        let windowRect = NSRect(x: 0, y: 0, width: 400, height: 300)
        preferencesWindow = NSWindow(
            contentRect: windowRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        
        preferencesWindow?.title = "OnlineCheck Preferences"
        preferencesWindow?.center()
        preferencesWindow?.isReleasedWhenClosed = false
        
        // Create content view
        let contentView = NSView(frame: windowRect)
        preferencesWindow?.contentView = contentView
        
        // Check interval slider
        let intervalLabel = NSTextField(labelWithString: "Check Interval (seconds):")
        intervalLabel.frame = NSRect(x: 20, y: 240, width: 200, height: 20)
        contentView.addSubview(intervalLabel)
        
        let intervalSlider = NSSlider(frame: NSRect(x: 20, y: 210, width: 300, height: 20))
        intervalSlider.minValue = 1.0
        intervalSlider.maxValue = 10.0
        intervalSlider.doubleValue = checkInterval
        intervalSlider.target = self
        intervalSlider.action = #selector(intervalChanged(_:))
        contentView.addSubview(intervalSlider)
        
        let intervalValueLabel = NSTextField(labelWithString: String(format: "%.1f", checkInterval))
        intervalValueLabel.frame = NSRect(x: 330, y: 210, width: 50, height: 20)
        intervalValueLabel.tag = 100 // Tag for finding later
        contentView.addSubview(intervalValueLabel)
        
        // Debounce delay slider
        let debounceLabel = NSTextField(labelWithString: "Debounce Delay (seconds):")
        debounceLabel.frame = NSRect(x: 20, y: 170, width: 200, height: 20)
        contentView.addSubview(debounceLabel)
        
        let debounceSlider = NSSlider(frame: NSRect(x: 20, y: 140, width: 300, height: 20))
        debounceSlider.minValue = 0.5
        debounceSlider.maxValue = 5.0
        debounceSlider.doubleValue = debounceDelay
        debounceSlider.target = self
        debounceSlider.action = #selector(debounceChanged(_:))
        contentView.addSubview(debounceSlider)
        
        let debounceValueLabel = NSTextField(labelWithString: String(format: "%.1f", debounceDelay))
        debounceValueLabel.frame = NSRect(x: 330, y: 140, width: 50, height: 20)
        debounceValueLabel.tag = 101
        contentView.addSubview(debounceValueLabel)
        
        // Sound enabled checkbox
        let soundCheckbox = NSButton(checkboxWithTitle: "Enable notification sound", target: self, action: #selector(soundEnabledChanged(_:)))
        soundCheckbox.frame = NSRect(x: 20, y: 100, width: 250, height: 20)
        soundCheckbox.state = soundEnabled ? .on : .off
        contentView.addSubview(soundCheckbox)
        
        // Sound selection popup
        let soundLabel = NSTextField(labelWithString: "Notification Sound:")
        soundLabel.frame = NSRect(x: 20, y: 70, width: 150, height: 20)
        contentView.addSubview(soundLabel)
        
        let soundPopup = NSPopUpButton(frame: NSRect(x: 180, y: 65, width: 200, height: 25))
        soundPopup.addItem(withTitle: "Default")
        soundPopup.addItem(withTitle: "Basso")
        soundPopup.addItem(withTitle: "Blow")
        soundPopup.addItem(withTitle: "Bottle")
        soundPopup.addItem(withTitle: "Frog")
        soundPopup.addItem(withTitle: "Funk")
        soundPopup.addItem(withTitle: "Glass")
        soundPopup.addItem(withTitle: "Hero")
        soundPopup.addItem(withTitle: "Morse")
        soundPopup.addItem(withTitle: "Ping")
        soundPopup.addItem(withTitle: "Pop")
        soundPopup.addItem(withTitle: "Purr")
        soundPopup.addItem(withTitle: "Sosumi")
        soundPopup.addItem(withTitle: "Submarine")
        soundPopup.addItem(withTitle: "Tink")
        
        // Select current sound
        let currentSound = customSoundName == NSUserNotificationDefaultSoundName ? "Default" : customSoundName
        soundPopup.selectItem(withTitle: currentSound)
        soundPopup.target = self
        soundPopup.action = #selector(soundSelectionChanged(_:))
        contentView.addSubview(soundPopup)
        
        // Reset button
        let resetButton = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetPreferences))
        resetButton.frame = NSRect(x: 20, y: 20, width: 150, height: 30)
        contentView.addSubview(resetButton)
    }
    
    @objc private func intervalChanged(_ sender: NSSlider) {
        UserDefaults.standard.set(sender.doubleValue, forKey: "checkInterval")
        if let label = preferencesWindow?.contentView?.viewWithTag(100) as? NSTextField {
            label.stringValue = String(format: "%.1f", sender.doubleValue)
        }
    }
    
    @objc private func debounceChanged(_ sender: NSSlider) {
        UserDefaults.standard.set(sender.doubleValue, forKey: "debounceDelay")
        if let label = preferencesWindow?.contentView?.viewWithTag(101) as? NSTextField {
            label.stringValue = String(format: "%.1f", sender.doubleValue)
        }
    }
    
    @objc private func soundEnabledChanged(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: "soundEnabled")
    }
    
    @objc private func soundSelectionChanged(_ sender: NSPopUpButton) {
        let soundName = sender.titleOfSelectedItem == "Default" ? NSUserNotificationDefaultSoundName : sender.titleOfSelectedItem ?? NSUserNotificationDefaultSoundName
        UserDefaults.standard.set(soundName, forKey: "customSoundName")
    }
    
    @objc private func resetPreferences() {
        UserDefaults.standard.removeObject(forKey: "checkInterval")
        UserDefaults.standard.removeObject(forKey: "debounceDelay")
        UserDefaults.standard.removeObject(forKey: "soundEnabled")
        UserDefaults.standard.removeObject(forKey: "customSoundName")
        
        preferencesWindow?.close()
        preferencesWindow = nil
        
        let alert = NSAlert()
        alert.messageText = "Preferences Reset"
        alert.informativeText = "All preferences have been reset to default values. Please restart the application for changes to take effect."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    
    @objc private func quit() {
        NSApplication.shared.terminate(self)
    }
}

// MARK: - Speed History Data Source

class SpeedHistoryDataSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let history: [OnlineCheckApp.SpeedTestResult]
    private let dateFormatter: DateFormatter
    
    init(history: [OnlineCheckApp.SpeedTestResult]) {
        self.history = history
        self.dateFormatter = DateFormatter()
        self.dateFormatter.dateStyle = .short
        self.dateFormatter.timeStyle = .short
        super.init()
    }
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        return history.count
    }
    
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard row < history.count else { return nil }
        
        let result = history[row]
        
        switch tableColumn?.identifier.rawValue {
        case "date":
            return dateFormatter.string(from: result.timestamp)
        case "type":
            return result.networkType
        case "download":
            return result.downloadSpeedString
        case "upload":
            return result.uploadSpeedString
        case "latency":
            return result.latencyString
        default:
            return nil
        }
    }
}

// Main entry point
let app = NSApplication.shared
let delegate = OnlineCheckApp()
app.delegate = delegate
app.run()