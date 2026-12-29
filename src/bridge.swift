// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Jeff Caldwell
// Carries bytes between one local TCP client (WowCube's uploader in Docker, see cube-install) and a cube.
//   cubebridge --list                 paired devices: address, connected 0/1, name
//   cubebridge --mac AA:BB:CC:DD:EE:FF   Bluetooth serial port (RFCOMM) of a paired cube
//   cubebridge --tcp host:port        a simulated cube instead (WOWCUBE_BT_IMITATION=1), for tests
// Connects to the cube first, then prints "READY <port>". The client has to begin with the 32 characters of $BRIDGE_TOKEN; anyone else is turned away.
// Ends when either side closes. Never sends anything itself.
import Foundation
import IOBluetooth

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)
func die(_ s: String, _ code: Int32 = 1) -> Never { print("ERROR \(s)"); exit(code) }

func tcp(_ host: String, _ port: UInt16, listen: Bool) -> (Int32, UInt16) {
    let s = socket(AF_INET, SOCK_STREAM, 0); var on: Int32 = 1
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &on, 4)
    var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr(host)
    var n = socklen_t(MemoryLayout<sockaddr_in>.size)
    let r = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p -> Int32 in
        if !listen { return connect(s, p, n) }
        if bind(s, p, n) != 0 || Darwin.listen(s, 1) != 0 { return -1 }
        return getsockname(s, p, &n) } }
    if r != 0 { die("\(listen ? "listen" : "connect") \(host):\(port): \(String(cString: strerror(errno)))") }
    return (s, UInt16(bigEndian: a.sin_port))
}
func writeAll(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) -> Bool {
    var at = 0
    while at < n { let k = write(fd, p + at, n - at); if k <= 0 { return false }; at += k }
    return true
}
var up = 0, down = 0
func finish(_ why: String) -> Never { print("CLOSED \(why); to cube \(up) B, from cube \(down) B"); exit(0) }

final class Cube: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var client: Int32 = -1, early = Data(), channel: IOBluetoothRFCOMMChannel?
    let sent = DispatchSemaphore(value: 0); var status: IOReturn = 0
    func rfcommChannelData(_ c: IOBluetoothRFCOMMChannel!, data p: UnsafeMutableRawPointer!, length n: Int) {
        down += n
        if client < 0 { early.append(p.assumingMemoryBound(to: UInt8.self), count: n) } else if !writeAll(client, p, n) { finish("uploader gone") }
    }
    func rfcommChannelWriteComplete(_ c: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status s: IOReturn) { status = s; sent.signal() }
    func rfcommChannelClosed(_ c: IOBluetoothRFCOMMChannel!) { finish("by the cube") }
}

let arg = CommandLine.arguments
if arg.count == 2, arg[1] == "--list" {
    for case let d as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] {
        print("\((d.addressString ?? "?").uppercased().replacingOccurrences(of: "-", with: ":"))\t\(d.isConnected() ? 1 : 0)\t\(d.name ?? "")") }
    exit(0)
}
guard arg.count == 3 else { die("usage: cubebridge --list | --mac <address> | --tcp <host:port>", 2) }

func serve(ready: @escaping (Int32) -> Void) {      // accepts one client on a background thread
    let token = Array((ProcessInfo.processInfo.environment["BRIDGE_TOKEN"] ?? "").utf8); if token.count != 32 { die("BRIDGE_TOKEN is not set", 2) }
    let (l, port) = tcp("127.0.0.1", 0, listen: true)
    print("READY \(port)")
    Thread.detachNewThread {
        while true {
            let c = accept(l, nil, nil); if c < 0 { die("accept") }
            var on: Int32 = 1, wait = timeval(tv_sec: 3, tv_usec: 0), said = [UInt8](repeating: 0, count: 32), n = 0
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &on, 4); setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            while n < 32 { let k = said.withUnsafeMutableBytes { read(c, $0.baseAddress! + n, 32 - n) }; if k <= 0 { break }; n += k }
            if n != 32 || zip(said, token).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) != 0 { close(c); print("turned away a program that is not ours"); continue }
            wait.tv_sec = 0; setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size)); close(l); ready(c); return
        }
    }
}

if arg[1] == "--tcp" {
    let hp = arg[2].split(separator: ":"); guard hp.count == 2, let p = UInt16(hp[1]) else { die("bad host:port", 2) }
    let (cube, _) = tcp(String(hp[0]), p, listen: false)
    serve { c in
        func pump(_ a: Int32, _ b: Int32, _ count: @escaping (Int) -> Void, _ why: String) {
            Thread.detachNewThread { var buf = [UInt8](repeating: 0, count: 65536)
                while true { let n = read(a, &buf, buf.count); if n <= 0 || !writeAll(b, buf, n) { finish(why) }; count(n) } } }
        pump(c, cube, { up += $0 }, "by the uploader"); pump(cube, c, { down += $0 }, "by the cube")
    }
    RunLoop.main.run()
}
guard arg[1] == "--mac", let dev = IOBluetoothDevice(addressString: arg[2].replacingOccurrences(of: ":", with: "-")) else { die("bad address", 2) }
if !dev.isPaired() { die("\(arg[2]) is not paired with this Mac", 3) }
let cube = Cube()
print("connecting to \(dev.name ?? arg[2])")
var r = dev.openConnection()
if r != kIOReturnSuccess { die(String(format: "no Bluetooth connection (0x%08x): is the cube awake and close by?", r), 3) }
let spp = IOBluetoothSDPUUID(uuid16: 0x1101)
dev.performSDPQuery(nil)
var id: BluetoothRFCOMMChannelID = 0
let end = Date().addingTimeInterval(12)
while id == 0 && Date() < end {
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    if let rec = dev.getServiceRecord(for: spp) { rec.getRFCOMMChannelID(&id) }
}
if id == 0 { die("the cube offers no serial service", 3) }
var ch: IOBluetoothRFCOMMChannel?
r = dev.openRFCOMMChannelSync(&ch, withChannelID: id, delegate: cube)
guard r == kIOReturnSuccess, let ch = ch else { die(String(format: "serial channel %d refused (0x%08x): restart the cube and try again", id, r), 3) }
cube.channel = ch
let mtu = max(64, Int(ch.getMTU()))
print("connected: channel \(id), \(mtu) B packets")
serve { c in
    DispatchQueue.main.sync { cube.client = c; if !cube.early.isEmpty { _ = cube.early.withUnsafeBytes { writeAll(c, $0.baseAddress!, $0.count) } } }
    let buf = UnsafeMutableRawPointer.allocate(byteCount: mtu, alignment: 8)
    while true {                                     // one packet at a time, so the cube sets the pace
        let n = read(c, buf, mtu); if n <= 0 { DispatchQueue.main.sync { _ = ch.close() }; finish("by the uploader") }
        var e: IOReturn = 0
        DispatchQueue.main.sync { e = ch.writeAsync(buf, length: UInt16(n), refcon: nil) }
        if e != kIOReturnSuccess { die(String(format: "send failed (0x%08x)", e)) }
        cube.sent.wait(); if cube.status != kIOReturnSuccess { die(String(format: "send failed (0x%08x)", cube.status)) }
        up += n
    }
}
RunLoop.main.run()
