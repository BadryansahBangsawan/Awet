import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class SystemInfoTests {
    @Test func modelNameFromIdentifierMapsKnownFamilies() {
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "MacBookPro18,3")) == ("MacBook Pro"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "MacBookAir10,1")) == ("MacBook Air"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "MacBook10,1")) == ("MacBook"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "Macmini9,1")) == ("Mac mini"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "iMac21,1")) == ("iMac"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "iMacPro1,1")) == ("iMac Pro"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "MacPro7,1")) == ("Mac Pro"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "Mac16,12")) == ("Mac"))
    }

    @Test func modelNameFallsBackToMacForUnknownOrMissingIdentifier() {
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: nil)) == ("Mac"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "")) == ("Mac"))
        #expect((SystemInfo.modelName(productName: nil, modelIdentifier: "VirtualMac2,1")) == ("Mac"))
    }

    @Test func modelNamePrefersProductNameWithoutItsDetailParenthetical() {
        #expect((SystemInfo.modelName(productName: "MacBook Air (13-inch, M4, 2025)", modelIdentifier: "Mac16,12")) == ("MacBook Air"))
        #expect((SystemInfo.modelName(productName: "Mac Studio", modelIdentifier: "Mac13,1")) == ("Mac Studio"))
        #expect((SystemInfo.modelName(productName: "   ", modelIdentifier: "Macmini9,1")) == ("Mac mini"), "A blank product name falls back to the identifier")
    }

    @Test func productNameDecodesNulTerminatedRegistryData() {
        let data = Data("MacBook Air (13-inch, M4, 2025)".utf8) + Data([0])
        #expect((SystemInfo.productName(fromRegistryData: data)) == ("MacBook Air (13-inch, M4, 2025)"))
        #expect((SystemInfo.productName(fromRegistryData: Data([0]))) == nil)
        #expect((SystemInfo.productName(fromRegistryData: Data())) == nil)
    }

    @Test func macOSVersionStringOmitsZeroPatch() {
        #expect((SystemInfo.macOSVersionString(OperatingSystemVersion(majorVersion: 26, minorVersion: 2, patchVersion: 0))) == ("macOS 26.2"))
        #expect((SystemInfo.macOSVersionString(OperatingSystemVersion(majorVersion: 15, minorVersion: 6, patchVersion: 1))) == ("macOS 15.6.1"))
    }

    @Test func liveValuesAreNonEmpty() {
        #expect(!(SystemInfo.modelName.isEmpty))
        #expect(SystemInfo.macOSVersion.hasPrefix("macOS "))
    }
}
