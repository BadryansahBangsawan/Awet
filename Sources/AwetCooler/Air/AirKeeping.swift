import AwetCore

/// Knows the air around the plate: which place this is, and how wet the air can be there.
@MainActor
protocol AirKeeping: AnyObject {
    var air: CoolerAir { get }
    var outsideDewPointC: Double? { get }
    var currentPlace: CoolerPlace? { get }
    var places: [CoolerPlace] { get }
    var hasLocationPermission: Bool { get }
    /// Called after any of the above changed.
    var onChange: (() -> Void)? { get set }
    /// The weather is asked only while this is true.
    var isNeeded: Bool { get set }
    func setAir(_ air: CoolerPlace.Air?, wifi: String?)
    func requestLocationPermission()
}
