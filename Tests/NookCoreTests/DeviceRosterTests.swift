import Foundation
import Testing
@testable import NookCore

private let t0 = Date(timeIntervalSince1970: 1_000)
private let pods = AudioDevice(address: "aa-bb-cc-dd-ee-01", name: "Test AirPods Pro", kind: .airpodsPro)
private let speaker = AudioDevice(address: "aa-bb-cc-dd-ee-02", name: "Test Speaker", kind: .speaker)

@Suite struct DeviceRosterTests {
    @Test func firstConnectFires() {
        var r = DeviceRoster()
        do { let v = r.connect(pods, at: t0); #expect(v) }
        #expect(r.devices == [pods])
    }

    @Test func duplicateConnectIsIgnored() {
        var r = DeviceRoster()
        do { let v = r.connect(pods, at: t0); #expect(v) }
        do { let v = r.connect(pods, at: t0.addingTimeInterval(0.3)); #expect(!v) }
        do { let v = r.connect(pods, at: t0.addingTimeInterval(30)); #expect(!v) }  // still connected
        #expect(r.devices.count == 1)
    }

    @Test func reconnectFlapWithinWindowIsQuiet() {
        var r = DeviceRoster()
        do { let v = r.connect(pods, at: t0); #expect(v) }
        do { let v = r.disconnect(address: pods.address); #expect(v == pods) }
        do { let v = r.connect(pods, at: t0.addingTimeInterval(1)); #expect(!v) }
        #expect(r.devices == [pods])  // still tracked, just no second toast
    }

    @Test func reconnectAfterWindowFires() {
        var r = DeviceRoster()
        do { let v = r.connect(pods, at: t0); #expect(v) }
        _ = r.disconnect(address: pods.address)
        do { let v = r.connect(pods, at: t0.addingTimeInterval(DeviceRoster.dedupeWindow + 1)); #expect(v) }
    }

    @Test func seededDevicesDoNotCountAsNewConnects() {
        var r = DeviceRoster()
        r.seed(pods)
        r.seed(pods)
        #expect(r.devices == [pods])
        do { let v = r.connect(pods, at: t0); #expect(!v) }  // the replayed notification at registration
    }

    @Test func disconnectReturnsDeviceWithBattery() {
        var r = DeviceRoster()
        _ = r.connect(pods, at: t0)
        _ = r.connect(speaker, at: t0)
        r.updateBattery(address: pods.address, Battery(left: 80, right: 75))
        let gone = r.disconnect(address: pods.address)
        #expect(gone?.battery == Battery(left: 80, right: 75))
        #expect(r.devices == [speaker])
        do { let v = r.disconnect(address: pods.address); #expect(v == nil) }
    }

    @Test func batteryUpdatesReportChangesAndNeverWipe() {
        var r = DeviceRoster()
        _ = r.connect(pods, at: t0)
        do { let v = r.updateBattery(address: pods.address, Battery(left: 80)); #expect(v) }
        do { let v = r.updateBattery(address: pods.address, Battery(left: 80)); #expect(!v) }  // unchanged
        do { let v = r.updateBattery(address: pods.address, nil); #expect(!v) }
        do { let v = r.updateBattery(address: pods.address, Battery()); #expect(!v) }
        #expect(r.devices.first?.battery == Battery(left: 80))
        do { let v = r.updateBattery(address: "aa-bb-cc-dd-ee-99", Battery(left: 10)); #expect(!v) }  // unknown device
    }

    @Test func repeatConnectKeepsKnownBattery() {
        var r = DeviceRoster()
        _ = r.connect(pods, at: t0)
        r.updateBattery(address: pods.address, Battery(caseLevel: 50))
        _ = r.connect(pods, at: t0.addingTimeInterval(0.5))
        #expect(r.devices.first?.battery == Battery(caseLevel: 50))
    }
}

@Suite struct DeviceClassifierTests {
    @Test func airPodsWinByNameEvenWithoutClass() {
        #expect(DeviceClassifier.kind(name: "Test AirPods Pro", major: 0, minor: 0) == .airpodsPro)
        #expect(DeviceClassifier.kind(name: "Test AirPods Max", major: 0, minor: 0) == .airpodsMax)
        #expect(DeviceClassifier.kind(name: "Test AirPods", major: 4, minor: 6) == .airpods)
        #expect(DeviceClassifier.kind(name: "Test Beats Studio", major: 0, minor: 0) == .beats)
    }

    @Test func audioMinorClassSplitsHeadphonesAndSpeakers() {
        #expect(DeviceClassifier.kind(name: "Test Cans", major: 4, minor: 6) == .headphones)
        #expect(DeviceClassifier.kind(name: "Test Headset", major: 4, minor: 1) == .headphones)
        #expect(DeviceClassifier.kind(name: "Test Box", major: 4, minor: 5) == .speaker)
        #expect(DeviceClassifier.kind(name: "Test Portable", major: 4, minor: 7) == .speaker)
        #expect(DeviceClassifier.kind(name: "Test Car", major: 4, minor: 8) == .other)
    }

    @Test func nonAudioDevicesAreRejected() {
        #expect(DeviceClassifier.kind(name: "Test Keyboard", major: 5, minor: 16) == nil)  // peripheral
        #expect(DeviceClassifier.kind(name: "Test Phone", major: 2, minor: 3) == nil)
        #expect(DeviceClassifier.kind(name: nil, major: 0, minor: 0) == nil)
    }

    @Test func outputDeviceAirPodsHelper() {
        #expect(OutputDeviceMonitor.isAirPods(name: "Test AirPods Pro"))
        #expect(!OutputDeviceMonitor.isAirPods(name: "MacBook Pro Speakers"))
        #expect(!OutputDeviceMonitor.isAirPods(name: nil))
    }
}
