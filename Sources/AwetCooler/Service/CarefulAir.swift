import AwetCore

/// Knows nothing about the air, so the plate stays at the careful 29.
@MainActor
final class CarefulAir: AirKeeping {
    let air = CoolerAir.careful
    let outsideDewPointC: Double? = nil
    let currentPlace: CoolerPlace? = nil
    let places: [CoolerPlace] = []
    let hasLocationPermission = false
    var onChange: (() -> Void)?
    var isNeeded = false
    func setAir(_ air: CoolerPlace.Air?, wifi: String?) {}
    func requestLocationPermission() {}
}
