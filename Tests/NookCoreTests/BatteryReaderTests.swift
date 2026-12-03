import Foundation
import Testing
@testable import NookCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct BatteryReaderTests {
    @Test func airPodsWithLeftRightAndCase() throws {
        let parsed = BatteryReader.parseSystemProfiler(try fixture("system_profiler_bluetooth"))
        #expect(parsed["aa-bb-cc-dd-ee-01"] == Battery(left: 85, right: 90, caseLevel: 62))
        #expect(parsed["aa-bb-cc-dd-ee-01"]?.headline == 85)
    }

    @Test func airPodsWithOnlyCase() throws {
        let parsed = BatteryReader.parseSystemProfiler(try fixture("system_profiler_bluetooth"))
        let b = try #require(parsed["aa-bb-cc-dd-ee-02"])
        #expect(b == Battery(caseLevel: 40))
        #expect(b.headline == nil)  // case level is not an earbud level
    }

    @Test func singleBatteryHeadset() throws {
        let parsed = BatteryReader.parseSystemProfiler(try fixture("system_profiler_bluetooth"))
        #expect(parsed["aa-bb-cc-dd-ee-03"] == Battery(single: 70))
        #expect(parsed["aa-bb-cc-dd-ee-03"]?.headline == 70)
    }

    @Test func disconnectedDevicesAreIgnored() throws {
        let parsed = BatteryReader.parseSystemProfiler(try fixture("system_profiler_bluetooth"))
        #expect(parsed["aa-bb-cc-dd-ee-06"] == nil)
    }

    @Test func malformedAndMissingFieldsAreUnknownNotZero() throws {
        let parsed = BatteryReader.parseSystemProfiler(try fixture("system_profiler_bluetooth"))
        // 0%, junk, >100 and "" all mean unknown, so the device has no battery entry at all.
        #expect(parsed["aa-bb-cc-dd-ee-04"] == nil)
        #expect(parsed["aa-bb-cc-dd-ee-05"] == nil)
        // Exactly the three devices with usable levels.
        #expect(Set(parsed.keys) == ["aa-bb-cc-dd-ee-01", "aa-bb-cc-dd-ee-02", "aa-bb-cc-dd-ee-03"])
        #expect(!parsed.values.contains { [$0.left, $0.right, $0.caseLevel, $0.single].contains(0) })
    }

    @Test func garbageInputGivesEmpty() {
        #expect(BatteryReader.parseSystemProfiler(Data()).isEmpty)
        #expect(BatteryReader.parseSystemProfiler(Data("not json".utf8)).isEmpty)
        #expect(BatteryReader.parseSystemProfiler(Data("[]".utf8)).isEmpty)
        #expect(BatteryReader.parseSystemProfiler(Data(#"{"SPBluetoothDataType": "x"}"#.utf8)).isEmpty)
        #expect(BatteryReader.parseSystemProfiler(Data(#"{"SPBluetoothDataType": [{}]}"#.utf8)).isEmpty)
    }

    @Test func addressNormalisationMatchesIOBluetooth() {
        #expect(BatteryReader.normaliseAddress("AA:BB:CC:DD:EE:0F") == "aa-bb-cc-dd-ee-0f")
        #expect(BatteryReader.normaliseAddress("aa-bb-cc-dd-ee-0f") == "aa-bb-cc-dd-ee-0f")
        #expect(BatteryReader.normaliseAddress(" AA-BB-CC-DD-EE-0F ") == "aa-bb-cc-dd-ee-0f")
        #expect(BatteryReader.isValidAddress("aa-bb-cc-dd-ee-0f"))
        #expect(!BatteryReader.isValidAddress("not-an-address"))
        #expect(!BatteryReader.isValidAddress("aa-bb-cc-dd-ee"))
    }

    @Test func percentParsing() {
        #expect(BatteryReader.percent("85%") == 85)
        #expect(BatteryReader.percent(" 100 % ") == 100)
        #expect(BatteryReader.percent(NSNumber(value: 7)) == 7)
        #expect(BatteryReader.percent("1%") == 1)
        #expect(BatteryReader.percent("0%") == nil)
        #expect(BatteryReader.percent("101%") == nil)
        #expect(BatteryReader.percent("-5%") == nil)
        #expect(BatteryReader.percent("") == nil)
        #expect(BatteryReader.percent(nil) == nil)
        #expect(BatteryReader.validPercent(0) == nil)
        #expect(BatteryReader.validPercent(255) == nil)  // unsigned char garbage
    }
}
