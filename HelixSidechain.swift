//
// HelixSidechain.swift
//
// A small macOS app that keeps the Side Chain of the open "Helix Stadium
// Native" plug-in window in Logic Pro forced to a chosen input (default
// Input 3). Switching performances (channel strips) via MIDI Program Change
// resets the side chain while the plug-in window keeps displaying the old
// value - this app reacts to every PC and re-applies the side chain
// immediately.
//
// Build with build.sh (swiftc, no Xcode project needed).
//

import SwiftUI
import Combine
import CoreMIDI
import Darwin
import AppKit
import ApplicationServices
import ServiceManagement

// MARK: - Log line model

struct LogLine: Identifiable {
    let id = UUID()
    let text: String
}

// MARK: - MIDI globals (C callbacks cannot capture context)

var midiClient = MIDIClientRef()
var midiInPort = MIDIPortRef()
var midiReady = false
var connectedSources: [(id: Int32, ref: MIDIEndpointRef)] = []

func endpointName(_ ep: MIDIEndpointRef) -> String {
    var cfName: Unmanaged<CFString>?
    guard MIDIObjectGetStringProperty(ep, kMIDIPropertyName, &cfName) == noErr,
          let name = cfName?.takeRetainedValue() else { return "?" }
    return name as String
}

func endpointId(_ ep: MIDIEndpointRef) -> Int32 {
    var id: Int32 = 0
    MIDIObjectGetIntegerProperty(ep, kMIDIPropertyUniqueID, &id)
    return id
}

func disconnectAllSources() {
    for c in connectedSources { _ = MIDIPortDisconnectSource(midiInPort, c.ref) }
    connectedSources.removeAll()
}

let midiReadProc: MIDIReadProc = { pktList, _, connRefCon in
    guard pktList.pointee.numPackets > 0 else { return }
    var srcName = "?"
    if let conn = connRefCon {
        srcName = endpointName(MIDIEndpointRef(UInt32(Int(bitPattern: conn))))
    }
    let firstOffset = MemoryLayout<MIDIPacketList>.offset(of: \MIDIPacketList.packet)!
    let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!
    var ptr = UnsafeRawPointer(pktList) + firstOffset
    for _ in 0..<pktList.pointee.numPackets {
        let packet = ptr.load(as: MIDIPacket.self)
        let length = Int(packet.length)
        if length >= 2 {
            let status = packet.data.0 & 0xF0
            if status == 0xC0 {
                let program = Int(packet.data.1)
                AppState.shared.handlePC(program: program, source: srcName)
            }
        }
        ptr += (dataOffset + length + 3) & ~3
    }
}

let midiNotifyProc: MIDINotifyProc = { notification, _ in
    let msg = notification.pointee.messageID
    if msg == .msgObjectAdded || msg == .msgObjectRemoved {
        DispatchQueue.main.async {
            guard AppState.shared.isRunning else { return }
            AppState.shared.disconnectAllSources()
            AppState.shared.connectSources()
        }
    }
}

// MARK: - App state

final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isRunning = false
    @Published var logLines: [LogLine] = []
    @Published var pcCount = 0
    @Published var fixCount = 0
    @Published var accessibilityGranted = AXIsProcessTrusted()

    let fixQueue = DispatchQueue(label: "helix.fix")
    let scriptQueue = DispatchQueue(label: "helix.script") // runs AppleScript off the UI thread
    var pendingFix: DispatchWorkItem?

    private init() {
        UserDefaults.standard.register(defaults: [
            "inputNumber": 3,
            "pcFilter": "",
            "ignoredPCs": "",
            "launchAtLogin": false,
        ])
        // NOTE: no work that touches AppState.shared here - the singleton is
        // still initializing and re-entering it deadlocks (start() is called
        // from ContentView.onAppear instead).
        logLine("Helix Sidechain 0.2 - watching for MIDI Program Changes")
    }

    // Settings are read live so the UI can change them any time
    var inputNumber: Int { UserDefaults.standard.integer(forKey: "inputNumber") }
    var pcFilter: Set<Int> {
        let raw = UserDefaults.standard.string(forKey: "pcFilter") ?? ""
        return Set(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    var ignoredPCs: Set<Int> {
        let raw = UserDefaults.standard.string(forKey: "ignoredPCs") ?? ""
        return Set(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    private static let logFileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HelixSidechain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("log.txt")
    }()

    func logLine(_ line: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let text = "\(df.string(from: Date())) \(line)"
        logLines.append(LogLine(text: text))
        if logLines.count > 400 { logLines.removeFirst(logLines.count - 400) }
        FileHandle.standardError.write(Data((text + "\n").utf8)) // mirror for debugging
        if let handle = try? FileHandle(forWritingTo: Self.logFileURL) {
            handle.seekToEndOfFile()
            handle.write(Data((text + "\n").utf8))
            try? handle.close()
        } else {
            try? (text + "\n").write(to: Self.logFileURL, atomically: true, encoding: .utf8)
        }
    }

    func log(_ line: String) {
        if Thread.isMainThread { logLine(line) }
        else { DispatchQueue.main.async { self.logLine(line) } }
    }

    func connectSources() {
        let n = MIDIGetNumberOfSources()
        for i in 0..<n {
            let src = MIDIGetSource(i)
            let name = endpointName(src)
            let id = endpointId(src)
            guard !connectedSources.contains(where: { $0.id == id }) else { continue }
            if MIDIPortConnectSource(midiInPort, src, UnsafeMutableRawPointer(bitPattern: Int(src))) == noErr {
                connectedSources.append((id, src))
                log("listening to MIDI input: \(name)")
            }
        }
    }

    func disconnectAllSources() {
        for c in connectedSources { _ = MIDIPortDisconnectSource(midiInPort, c.ref) }
        connectedSources.removeAll()
    }

    func start() {
        guard !isRunning else { return }
        if !midiReady {
            var s = MIDIClientCreate("Helix Sidechain" as CFString, midiNotifyProc, nil, &midiClient)
            guard s == noErr else { log("MIDI client creation failed (\(s))"); return }
            s = MIDIInputPortCreate(midiClient, "Input" as CFString, midiReadProc, nil, &midiInPort)
            guard s == noErr else { log("MIDI port creation failed (\(s))"); return }
            midiReady = true
        }
        connectSources()
        isRunning = true
        accessibilityGranted = AXIsProcessTrusted()
        if !accessibilityGranted {
            log("WARNING: Accessibility permission missing - fixes will fail until you grant it (yellow banner above)")
        }
        log("watching - keep Logic Pro open with the Helix Stadium Native window")
    }

    func checkAccessibility() {
        let now = AXIsProcessTrusted()
        accessibilityGranted = now
        log(now ? "Accessibility permission: granted"
                : "Accessibility permission: still missing - add Helix Sidechain in System Settings > Privacy & Security > Accessibility")
    }

    func handlePC(program: Int, source: String) {
        // called from the MIDI thread
        if ignoredPCs.contains(program) {
            log("MIDI Program Change \(program) from \(source) ignored (on the ignore list)")
            return
        }
        if !pcFilter.isEmpty && !pcFilter.contains(program) { return }
        DispatchQueue.main.async { self.pcCount += 1 }
        log("MIDI Program Change \(program) received from \(source)")
        fixQueue.async {
            self.pendingFix?.cancel()
            let work = DispatchWorkItem { self.runFix(trigger: "PC \(program)") }
            self.pendingFix = work
            self.fixQueue.asyncAfter(deadline: .now() + 0.1, execute: work)
        }
    }

    func runFix(trigger: String) {
        fixQueue.async {
            guard let scriptPath = Bundle.main.path(forResource: "fix", ofType: "applescript"),
                  let rawSource = try? String(contentsOfFile: scriptPath, encoding: .utf8) else {
                self.log("ERROR: could not load fix.applescript from app bundle")
                return
            }
            let input = self.inputNumber
            let source = rawSource.replacingOccurrences(of: "«TARGET»", with: "Input \(input)")
            self.log("\(trigger): applying side chain Input \(input)...")
            // Run in-process (NSAppleScript, attributed to this app) but on a
            // dedicated background queue so the UI never freezes during the
            // ~5-30s the Logic script takes.
            self.scriptQueue.async {
                DispatchQueue.main.async { self.fixCount += 1 }
                var errorDict: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&errorDict)
                if let errorDict = errorDict {
                    let brief = errorDict[NSAppleScript.errorBriefMessage] as? String ?? "unknown error"
                    let message = errorDict[NSAppleScript.errorMessage] as? String ?? ""
                    self.log("  \(brief) \(message)")
                    self.log("fix FAILED - permissions granted?")
                } else {
                    self.log("  \(result?.stringValue ?? "(no output)")")
                    self.log("fix finished OK")
                }
            }
        }
    }
}

// MARK: - UI

struct ContentView: View {
    @ObservedObject private var state = AppState.shared
    @AppStorage("inputNumber") private var inputNumber: Int = 3
    @AppStorage("pcFilter") private var pcFilter: String = ""
    @AppStorage("ignoredPCs") private var ignoredPCs: String = ""
    @AppStorage("launchAtLogin") private var launchAtLogin: Bool = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Circle()
                    .fill(state.isRunning ? Color.green : Color.red)
                    .frame(width: 12, height: 12)
                Text(state.isRunning ? "Watching for Program Changes" : "Starting...")
                    .font(.headline)
                Spacer()
                Text("PCs: \(state.pcCount)    Fixes: \(state.fixCount)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !state.accessibilityGranted {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility permission required").font(.headline)
                        Text("Open System Settings > Privacy & Security > Accessibility, click +, choose Helix Sidechain (in Applications), and make sure it's switched on. Then come back here and click Re-check.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open System Settings") { openAccessibilityPane() }
                    Button("Re-check") { state.checkAccessibility() }
                }
                .padding(10)
                .background(Color.yellow.opacity(0.12))
                .cornerRadius(8)
            }

            GroupBox("Settings") {
                VStack(alignment: .leading, spacing: 10) {
                    Stepper("Side chain: Input \(inputNumber)", value: $inputNumber, in: 1...16)
                    TextField("Program Changes to react to (e.g. 1,2,5 - empty = all)", text: $pcFilter)
                    TextField("Never react to these (e.g. 45 - in-plug toggles like wah on/off)", text: $ignoredPCs)
                    Toggle("Launch at Login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { newValue in
                            launchAtLogin = newValue
                            setLoginItem(newValue)
                        }
                    ))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("Activity") {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(state.logLines) { line in
                                Text(line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .id(line.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                    .onChange(of: state.logLines.count) { _ in
                        if let last = state.logLines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .frame(minHeight: 180)
            }

            Text("How it works: with Logic Pro open and the Helix Stadium Native plug-in window visible, every incoming MIDI Program Change re-applies the side chain. Each fix briefly brings Logic to the front.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 580, minHeight: 620)
        .onAppear { state.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.checkAccessibility()
        }
    }

    func openAccessibilityPane() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func setLoginItem(_ on: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if on { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                state.log(on ? "launch at login enabled" : "launch at login disabled")
            } catch {
                state.log("launch at login error: \(error.localizedDescription)")
            }
        } else {
            state.log("launch at login requires macOS 13 or newer")
        }
    }
}

@main
struct HelixSidechainApp: App {
    var body: some Scene {
        WindowGroup("Helix Sidechain") {
            ContentView()
        }
    }
}
