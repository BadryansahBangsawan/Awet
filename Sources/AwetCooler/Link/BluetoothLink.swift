import AwetCore
import CoreBluetooth
import Foundation

/// The way to the cooler, real or simulated. Everything happens on one queue.
protocol CoolerConnecting: AnyObject {
    var onEvent: ((GuardEvent) -> Void)? { get set }
    func open()
    func search()
    func stopSearch()
    func connect(_ cooler: UUID)
    func disconnect()
    func write(_ command: CoolerCommand)
}

/// Bluetooth without any rule of its own: those are in `GuardCore`. It looks only at the cooler's service, and only A001 in it is written.
final class BluetoothLink: NSObject, CoolerConnecting {
    private static let service = CBUUID(string: "0000A0A0-3C17-D293-8E48-14FE2E4DA212")
    private static let commands = CBUUID(string: "A001")
    private static let answers = CBUUID(string: "A002")

    var onEvent: ((GuardEvent) -> Void)?
    private let queue: DispatchQueue
    private var central: CBCentralManager?
    private var cooler: CBPeripheral?
    private var input: CBCharacteristic?
    /// What the search came across. `retrievePeripherals` does not know a cooler that was never connected.
    private var seen: [UUID: CBPeripheral] = [:]
    private var writes = WaitingWrites()

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func open() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // Not by service: the cooler is known by its name only.
    func search() {
        seen = [:]
        central?.scanForPeripherals(withServices: nil)
    }
    func stopSearch() { central?.stopScan() }

    func connect(_ id: UUID) {
        guard let central else { return }
        guard let known = cooler?.identifier == id ? cooler : seen[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            // Not from inside the core's own turn.
            queue.async { [weak self] in self?.onEvent?(.missing) }
            return
        }
        cooler = known
        forgetInput()
        known.delegate = self
        central.connect(known)
    }

    private func forgetInput() {
        input = nil
        writes = WaitingWrites()
    }

    func disconnect() {
        forgetInput()
        if let cooler { central?.cancelPeripheralConnection(cooler) }
    }

    func write(_ command: CoolerCommand) {
        guard input != nil else { return }
        writes.add(command, at: GuardClock.now)
        flush()
    }

    private func flush() {
        guard let cooler, let input, cooler.state == .connected else { return }
        while let next = writes.next(canSend: cooler.canSendWriteWithoutResponse, at: GuardClock.now) {
            cooler.writeValue(next.bytes, for: input, type: .withoutResponse)
        }
    }

    /// Below `poweredOff` every peripheral is invalid and has to be retrieved again (CBCentralManager.h).
    static func keepsPeripherals(_ state: CBManagerState) -> Bool { state.rawValue >= CBManagerState.poweredOff.rawValue }
}

extension BluetoothLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { forgetInput() }
        if !Self.keepsPeripherals(central.state) {
            cooler = nil
            seen = [:]
        }
        onEvent?(.radio(Self.radio(central.state, CBCentralManager.authorization)))
    }

    static func radio(_ state: CBManagerState, _ permission: CBManagerAuthorization) -> GuardEvent.Radio {
        switch state {
        case .poweredOn: .on
        // While macOS still asks, the answer is open.
        case .unauthorized: permission == .notDetermined ? .unsure : .denied
        case .poweredOff, .unsupported: .off
        case .unknown, .resetting: .unsure
        @unknown default: .unsure
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber
    ) {
        guard CoolerName.isCooler(advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name) else { return }
        seen[peripheral.identifier] = peripheral
        // 127 means that the strength is not known.
        onEvent?(.found(peripheral.identifier, signal: rssi.intValue == 127 ? -128 : rssi.intValue))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == cooler else { return }
        onEvent?(.connected)
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { lost(peripheral) }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { lost(peripheral) }

    private func lost(_ peripheral: CBPeripheral) {
        guard peripheral == cooler else { return }
        forgetInput()
        onEvent?(.lost)
    }
}

extension BluetoothLink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == Self.service {
            peripheral.discoverCharacteristics([Self.commands, Self.answers], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == cooler, service.uuid == Self.service else { return }
        let found = service.characteristics ?? []
        guard let commands = found.first(where: { $0.uuid == Self.commands }), let answers = found.first(where: { $0.uuid == Self.answers })
        else { return }
        input = commands
        peripheral.setNotifyValue(true, for: answers)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == cooler, input != nil, characteristic.uuid == Self.answers, characteristic.isNotifying else { return }
        onEvent?(.ready)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral == cooler { flush() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == cooler, characteristic.uuid == Self.answers, let value = characteristic.value,
            let reading = CoolerReading(frame: value, date: Date())
        else { return }
        onEvent?(.reading(reading))
    }
}
