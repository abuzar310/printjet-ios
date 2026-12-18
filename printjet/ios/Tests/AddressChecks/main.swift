import Foundation

// Checks for the printer status check's address order and wording
// (Sources/PrintJet/PrinterAddresses.swift; the AirPrint part needs UIKit and isn't built here).
//   Tests/run-address-checks.sh

var failures = 0
var checks = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
func expectEqual<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
    expect(got == want, "got \(got), want \(want)", line: line)
}

// The HP on the owner's phone: its two Bonjour names, its host name and its IP address, in the
// order discovery lists them.
let secureName = URL(string: "ipps://HP%20Smart%20Tank%20580-590%20series%20%5B57D5B5%5D._ipps._tcp.local.")!
let plainName = URL(string: "ipp://HP%20Smart%20Tank%20580-590%20series%20%5B57D5B5%5D._ipp._tcp.local.")!
let host = URL(string: "ipp://HP57D5B5.local:631/ipp/print")!
let ip = URL(string: "ipp://192.168.1.6:631/ipp/print")!
let all = [secureName, plainName, host, ip]

// MARK: - Order

expectEqual(PrinterAddresses.order(all, first: nil), all)
// The address that answered last time goes first, once.
expectEqual(PrinterAddresses.order(all, first: ip), [ip, secureName, plainName, host])
expectEqual(PrinterAddresses.order(all, first: host), [host, secureName, plainName, ip])
expectEqual(PrinterAddresses.order(all, first: secureName), all)
// A host name from last time goes first even before discovery has found it again.
expectEqual(PrinterAddresses.order([secureName, plainName], first: host), [host, secureName, plainName])
// An IP address from last time that the printer no longer advertises isn't asked first: DHCP may
// have given it to another device.
let oldIP = URL(string: "ipp://192.168.1.99:631/ipp/print")!
expectEqual(PrinterAddresses.order(all, first: oldIP), all)
expectEqual(PrinterAddresses.order([], first: oldIP), [])
expectEqual(PrinterAddresses.order([], first: host), [host])

// MARK: - Kinds of address

expect(PrinterAddresses.isIPAddress(ip), "IPv4")
expect(PrinterAddresses.isIPAddress(URL(string: "ipp://[fe80::1c2b:3cff:fe4d:5e6f]:631/ipp/print")!), "IPv6")
expect(PrinterAddresses.isIPAddress(URL(string: "ipp://[fe80::1%25en0]:631/ipp/print")!), "IPv6 with an interface")
expect(!PrinterAddresses.isIPAddress(host), "host name")
expect(!PrinterAddresses.isIPAddress(secureName), "Bonjour name")
expect(!PrinterAddresses.isIPAddress(URL(string: "ipp://192.168.1.example:631/")!), "almost an IP")
expectEqual(PrinterAddresses.kind(secureName), "Bonjour name")
expectEqual(PrinterAddresses.kind(plainName), "Bonjour name")
expectEqual(PrinterAddresses.kind(host), "Host name")
expectEqual(PrinterAddresses.kind(ip), "IP address")

// MARK: - What each row says

let now = Date()
expectEqual(PrinterAddresses.outcome(AddressCheck(url: host, ok: true, date: now)), "Answered")
expectEqual(PrinterAddresses.outcome(AddressCheck(url: ip, ok: false, date: now, tried: false)),
            "Not tried (an earlier address answered)")
expectEqual(PrinterAddresses.outcome(AddressCheck(url: secureName, ok: false, date: now)), "No answer")
expectEqual(PrinterAddresses.outcome(AddressCheck(url: secureName, ok: false, date: now,
                                                  detail: PrinterAddresses.reason(timedOut: true, seconds: 4))),
            "No answer: timed out after 4 s")
expectEqual(PrinterAddresses.outcome(AddressCheck(url: secureName, ok: false, date: now,
                                                  detail: PrinterAddresses.reason(timedOut: false, seconds: 0.43))),
            "No answer: AirPrint gave up after 0.4 s")
expect(PrinterAddresses.timeout <= 5, "a few seconds per address")

print("address checks: \(checks - failures)/\(checks) passed")
exit(failures == 0 ? 0 : 1)
