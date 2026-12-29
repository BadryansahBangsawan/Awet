import AwetCore
import Testing
@testable import AwetCooler

/// The numbers the screens show are the ones the air and the guard work with.
struct AirConstantsTests {
    @Test func theDewPointOfTheACRoomFollowsFromItsTemperatureAndHumidity() {
        #expect(AirMath.dewPoint(celsius: CoolerAir.acRoomC, humidity: CoolerAir.acHumidity).rounded() == CoolerAir.acDewPointC)
        #expect(CoolerAir.airConditionedRoom.lowestPlateC == 20)
    }
}
