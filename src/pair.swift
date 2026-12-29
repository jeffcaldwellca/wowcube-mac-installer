// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Jeff Caldwell
// Finds and pairs a cube, for when System Settings does not list it by name.
//   cubepair --scan                looks for devices for 15 s: address, name
//   cubepair <AA:BB:CC:DD:EE:FF>   pairs that cube; refuses anything whose name does not start with "wow"
import Foundation
import IOBluetooth

setvbuf(stdout, nil, _IOLBF, 0)
func colons(_ s: String?) -> String { (s ?? "?").uppercased().replacingOccurrences(of: "-", with: ":") }

final class Scan: NSObject, IOBluetoothDeviceInquiryDelegate {
    var done = false, found = 0
    func deviceInquiryDeviceFound(_ i: IOBluetoothDeviceInquiry!, device d: IOBluetoothDevice!) {
        found += 1
        print("\(colons(d.addressString))\t\(d.name ?? "(no name yet)")")
    }
    func deviceInquiryDeviceNameUpdated(_ i: IOBluetoothDeviceInquiry!, device d: IOBluetoothDevice!, devicesRemaining n: UInt32) {
        print("\(colons(d.addressString))\t\(d.name ?? "")")
    }
    func deviceInquiryComplete(_ i: IOBluetoothDeviceInquiry!, error e: IOReturn, aborted: Bool) { done = true }
}

final class Pairing: NSObject, IOBluetoothDevicePairDelegate {
    func devicePairingUserConfirmationRequest(_ s: Any!, numericValue n: BluetoothNumericValue) {
        let pair = s as? IOBluetoothDevicePair
        print("\(pair?.device()?.name ?? "?") \(colons(pair?.device()?.addressString)) offers code \(String(format: "%06u", n)). If the cube shows a code, it must be the same.\nPair with it? [y/N] ", terminator: ""); fflush(stdout)
        let yes = ["y", "yes"].contains((readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased())
        pair?.replyUserConfirmation(yes)
        if !yes { print("not paired"); pair?.stop(); exit(1) }
    }
    func devicePairingPINCodeRequest(_ s: Any!) {
        print("ERROR the cube asks for a PIN, which is not supported")
        (s as? IOBluetoothDevicePair)?.stop()
        exit(4)
    }
    func devicePairingFinished(_ s: Any!, error e: IOReturn) {
        let ok = e == kIOReturnSuccess && (s as? IOBluetoothDevicePair)?.device()?.isPaired() == true
        print(ok ? "paired" : String(format: "ERROR not paired (0x%08x)", e))
        exit(ok ? 0 : 1)
    }
}

guard CommandLine.arguments.count == 2 else { print("usage: cubepair --scan | <address>"); exit(2) }
let arg = CommandLine.arguments[1]

if arg == "--scan" {
    let scan = Scan()
    guard let inquiry = IOBluetoothDeviceInquiry(delegate: scan) else { print("ERROR cannot scan"); exit(1) }
    inquiry.inquiryLength = 15
    inquiry.updateNewDeviceNames = true
    let r = inquiry.start()
    guard r == kIOReturnSuccess else { print(String(format: "ERROR cannot scan (0x%08x): is Bluetooth on?", r)); exit(1) }
    let end = Date().addingTimeInterval(40)
    while !scan.done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
    if scan.found == 0 { print("nothing found: is the cube awake, close by and not connected to a phone?") }
    exit(0)
}

guard let device = IOBluetoothDevice(addressString: arg.replacingOccurrences(of: ":", with: "-")) else { print("ERROR bad address"); exit(2) }
if device.isPaired() { print("already paired: \(device.name ?? "-")"); exit(0) }
_ = device.remoteNameRequest(nil, withPageTimeout: 16000)
guard (device.name ?? "").lowercased().hasPrefix("wow") else { print("ERROR not a WOWCube: \(device.name ?? "no answer")"); exit(3) }
let delegate = Pairing()
guard let pairing = IOBluetoothDevicePair(device: device) else { print("ERROR cannot pair"); exit(1) }
pairing.delegate = delegate
print("pairing with \(device.name ?? arg)")
let started = pairing.start()
guard started == kIOReturnSuccess else { print(String(format: "ERROR cannot pair (0x%08x)", started)); exit(1) }
RunLoop.main.run(until: Date().addingTimeInterval(45))
print("ERROR no answer in 45 s")
exit(1)
