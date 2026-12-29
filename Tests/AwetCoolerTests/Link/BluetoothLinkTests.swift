import CoreBluetooth
import Testing
@testable import AwetCooler

struct BluetoothLinkTests {
    /// Only reads the mapping: no central manager, so no question for permission.
    @Test func statesOfBluetooth() {
        #expect(BluetoothLink.radio(.poweredOn, .allowedAlways) == .on)
        #expect(BluetoothLink.radio(.poweredOff, .allowedAlways) == .off)
        #expect(BluetoothLink.radio(.unsupported, .notDetermined) == .off)
        #expect(BluetoothLink.radio(.unauthorized, .denied) == .denied)
        #expect(BluetoothLink.radio(.unauthorized, .restricted) == .denied)
        #expect(BluetoothLink.radio(.unauthorized, .notDetermined) == .unsure)
        #expect(BluetoothLink.radio(.unknown, .notDetermined) == .unsure)
        #expect(BluetoothLink.radio(.resetting, .allowedAlways) == .unsure)
    }
}
