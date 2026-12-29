import AwetCooler
import AwetCore
import AwetIsland

extension CoolerNews {
    /// The words of each notice of the cooler.
    init(_ notice: CoolerNotice) {
        self = switch notice {
        case .outOfReach:
            CoolerNews(
                id: "outOfReach", title: t("Koneksi ke pendingin putus"), detail: t("Cabut dayanya kalau masih dingin."),
                icon: .triangleAlert, isTrouble: true)
        case .dew: CoolerNews(id: "dew", title: t("Udara lembap, dinginnya saya tahan"), icon: .droplets)
        case .weakAdapter: CoolerNews(id: "weakAdapter", title: t("Adaptor lemah, dinginnya saya turunin"), icon: .plugZap)
        case .chipUnreadable: CoolerNews(id: "chipUnreadable", title: t("Suhu chip nggak kebaca, kipas aja"), icon: .cpu)
        case .noEffect:
            CoolerNews(id: "noEffect", title: t("Pendinginnya nggak nurut"), detail: t("Cabut-colok dayanya."), icon: .batteryWarning)
        case .guardFailed:
            CoolerNews(
                id: "guardFailed", title: t("Pendingin nggak bisa saya atur"), detail: t("Cabut dayanya kalau masih dingin."),
                icon: .triangleAlert, isTrouble: true)
        }
    }
}
