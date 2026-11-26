//
// helix-pc-listener.swift
//
// Listens for MIDI Program Change messages and re-applies the Helix Stadium
// Native side chain (Input > Input 3) in Logic Pro. Switching performances
// (channel strips) via PC resets the side chain to None while the plug-in
// window keeps displaying the old value - this reacts the moment it happens.
//
// Usage:
//   ./helix-pc-listener                  run: triggers the fix script on every PC
//   ./helix-pc-listener --dry-run        log PCs but don't run the fix
//   ./helix-pc-listener --selftest       inject a virtual PC to test detection
//   ./helix-pc-listener --list-sources   print MIDI input sources and exit
//
// Environment knobs:
//   HELIX_FIX_SCRIPT    path of the fix script
//                       (default ~/helix-sidechain.applescript)
//   HELIX_SOURCE_FILTER only listen to inputs whose name contains this
//                       substring, case-insensitive (default: all inputs)
//   HELIX_PC_FILTER     comma-separated program numbers to react to
//                       (default: all)
//
// Compile:
//   swiftc -O -swift-version 5 helix-pc-listener.swift -o helix-pc-listener -framework CoreMIDI
//
// Note: the fix script activates Logic (AppleScript can only reach Logic's
// windows while it is frontmost), so each PC briefly brings Logic forward.
//

import Foundation
import CoreMIDI
import Darwin

setbuf(stdout, nil) // line-buffered logging even when redirected to a file

// MARK: - Configuration

let env = ProcessInfo.processInfo.environment
let args = Set(CommandLine.arguments.dropFirst())

let dryRun = args.contains("--dry-run")
let selfTest = args.contains("--selftest")

let fixDelay = 0.1 // seconds after the last PC before running the fix
let fixScript = env["HELIX_FIX_SCRIPT"] ?? (NSHomeDirectory() + "/helix-sidechain.applescript")
let sourceFilter = (env["HELIX_SOURCE_FILTER"] ?? "").lowercased()
let pcFilter: Set<Int> = {
    guard let raw = env["HELIX_PC_FILTER"] else { return [] }
    return Set(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
}()

let queue = DispatchQueue(label: "helix.pc.listener")
var pendingFix: DispatchWorkItem?
var fixCount = 0

func log(_ msg: String) {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss"
    print("\(df.string(from: Date())) \(msg)")
}

// MARK: - Fix trigger (debounced: a burst of PCs becomes one fix)

func triggerFix(program: Int) {
    queue.async {
        pendingFix?.cancel()
        let work = DispatchWorkItem {
            fixCount += 1
            if dryRun {
                log("[dry-run] PC \(program): would now run osascript \(fixScript)")
            } else {
                log("PC \(program): running fix #\(fixCount) (osascript \(fixScript))")
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = [fixScript]
                do {
                    try p.run()
                    p.waitUntilExit()
                    log("fix #\(fixCount) finished (exit \(p.terminationStatus))")
                } catch {
                    log("fix #\(fixCount) FAILED to launch: \(error)")
                }
            }
        }
        pendingFix = work
        queue.asyncAfter(deadline: .now() + fixDelay, execute: work)
    }
}

// MARK: - MIDI plumbing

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

var client = MIDIClientRef()
var inPort = MIDIPortRef()
var connected: [(id: Int32, ref: MIDIEndpointRef)] = []

func connectSources(reason: String) {
    let n = MIDIGetNumberOfSources()
    for i in 0..<n {
        let src = MIDIGetSource(i)
        let name = endpointName(src)
        let id = endpointId(src)
        guard !connected.contains(where: { $0.id == id }) else { continue }
        if !sourceFilter.isEmpty && !name.lowercased().contains(sourceFilter) { continue }
        if MIDIPortConnectSource(inPort, src, UnsafeMutableRawPointer(bitPattern: Int(src))) == noErr {
            connected.append((id, src))
            log("listening to MIDI input: \(name)")
        }
    }
    _ = reason
}

func disconnectAll() {
    for c in connected { _ = MIDIPortDisconnectSource(inPort, c.ref) }
    connected.removeAll()
}

let readProc: MIDIReadProc = { pktList, _, connRefCon in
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
                if pcFilter.isEmpty || pcFilter.contains(program) {
                    log("MIDI Program Change \(program) received from \(srcName)")
                    triggerFix(program: program)
                }
            }
        }
        ptr += (dataOffset + length + 3) & ~3
    }
}

let notifyProc: MIDINotifyProc = { notification, _ in
    let msg = notification.pointee.messageID
    if msg == .msgObjectAdded || msg == .msgObjectRemoved {
        disconnectAll()
        connectSources(reason: "MIDI setup changed")
    }
}

// MARK: - Main

if args.contains("--list-sources") {
    let n = MIDIGetNumberOfSources()
    if n == 0 { print("(no MIDI input sources found)") }
    for i in 0..<n { print("\(i): \(endpointName(MIDIGetSource(i)))") }
    exit(0)
}

var status = MIDIClientCreate("Helix PC Listener" as CFString, notifyProc, nil, &client)
guard status == noErr else { log("MIDIClientCreate failed: \(status)"); exit(1) }
status = MIDIInputPortCreate(client, "Input" as CFString, readProc, nil, &inPort)
guard status == noErr else { log("MIDIInputPortCreate failed: \(status)"); exit(1) }

log("Helix PC listener started - fix delay \(fixDelay)s, script: \(fixScript)\(dryRun ? " (DRY-RUN)" : "")")
connectSources(reason: "startup")
if connected.isEmpty { log("note: no matching MIDI inputs yet - will attach when devices appear") }

if selfTest {
    log("SELFTEST: creating virtual source and sending PC 3...")
    var testSrc = MIDIEndpointRef()
    if MIDISourceCreate(client, "Helix Selftest" as CFString, &testSrc) == noErr {
        connectSources(reason: "selftest") // pick up the new virtual input
        Thread.sleep(forTimeInterval: 0.3)
        var packet = MIDIPacket()
        packet.timeStamp = 0
        packet.length = 2
        packet.data.0 = 0xC0
        packet.data.1 = 3
        var list = MIDIPacketList(numPackets: 1, packet: packet)
        let rs = MIDIReceived(testSrc, &list)
        log("SELFTEST: PC 3 sent (status \(rs))")
    } else {
        log("SELFTEST: could not create virtual source")
    }
}

dispatchMain()
