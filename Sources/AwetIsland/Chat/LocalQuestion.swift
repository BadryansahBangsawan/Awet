import AwetCore
import Foundation

/// Sentences Awet understands by itself, in Indonesian and English. Everything else is work for an agent, so when in
/// doubt this says nothing: taking a real prompt away from the agent is worse than spending a little quota.
enum LocalQuestion: Equatable {
    case quota(AgentTool?)
    case battery
    case setLimit(Int)
    case chargeFull
    case junk
    case clean
    case hello
    case trick(Trick)

    enum Trick: Equatable { case hop, sit, nap, walk }

    static func match(_ text: String) -> LocalQuestion? {
        let words = tokens(text)
        guard !words.isEmpty, words.count <= 9, !text.contains("\n"), !text.contains("/"), !text.contains("`") else { return nil }
        let set = Set(words)
        // Words that belong to building something: "tambahin kuota di api" is a job, not a question.
        guard set.isDisjoint(with: workWords) else { return nil }

        if let trick = tricks[words.joined(separator: " ")] { return .trick(trick) }
        if words.count <= 3, let first = words.first, greetingWords.contains(first), set.subtracting(greetingWords).isSubset(of: friendlyWords) { return .hello }

        let rest = set.subtracting(fillerWords)
        let aboutBattery = !rest.isDisjoint(with: batteryWords), aboutQuota = !rest.isDisjoint(with: quotaWords)
        let aboutJunk = !rest.isDisjoint(with: junkWords)
        let numbers = words.compactMap(number)

        if aboutBattery || !rest.isDisjoint(with: limitWords), !aboutQuota, !aboutJunk {
            let others = rest.subtracting(batteryWords).subtracting(limitWords).subtracting(fullWords).subtracting(detailWords).filter { number($0) == nil }
            if others.isEmpty {
                if let n = numbers.first, numbers.count == 1, ChargeSettings.limitRange.contains(n),
                    !rest.isDisjoint(with: limitWords) || !rest.isDisjoint(with: chargeWords), set.isDisjoint(with: askingWords) {
                    return n == 100 && rest.isDisjoint(with: limitWords) ? .chargeFull : .setLimit(n)
                }
                if aboutBattery, numbers.isEmpty, !rest.isDisjoint(with: fullWords), set.isDisjoint(with: askingWords) { return .chargeFull }
                if aboutBattery, numbers.isEmpty { return .battery }
            }
        }
        if aboutQuota, rest.subtracting(quotaWords).subtracting(toolWords).subtracting(leftWords).isEmpty {
            let tool: AgentTool? = set.contains("claude") ? .claudeCode : set.contains("codex") ? .codex : nil
            return .quota(tool)
        }
        if aboutJunk || !rest.isDisjoint(with: sweepWords) {
            let others = rest.subtracting(junkWords).subtracting(sweepWords).subtracting(placeWords)
            if others.isEmpty {
                if !rest.isDisjoint(with: sweepWords), set.isDisjoint(with: askingWords) { return .clean }
                if aboutJunk { return .junk }
            }
        }
        return nil
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "%") }.map(String.init)
    }

    private static func number(_ word: String) -> Int? { Int(word.replacingOccurrences(of: "%", with: "")) }

    private static let workWords: Set<String> = [
        "tambah", "tambahin", "tambahkan", "buat", "bikin", "buatin", "bikinin", "buatkan", "fix", "perbaiki", "benerin", "betulin",
        "refactor", "file", "code", "kode", "kodenya", "function", "fungsi", "test", "tes", "api", "commit", "push", "deploy", "halaman",
        "page", "add", "create", "build", "write", "tulis", "implement", "update", "ubah", "ganti", "component", "komponen", "branch",
        "folder", "database", "query", "import", "script", "bug", "error", "feature", "fitur", "repo", "proyek", "project",
    ]
    private static let askingWords: Set<String> = ["berapa", "brp", "how", "what", "apa", "apakah", "kenapa", "why", "is", "gimana", "status"]
    private static let fillerWords: Set<String> = askingWords.union([
        "saya", "aku", "gue", "gw", "kamu", "ku", "ya", "yah", "dong", "nih", "sih", "deh", "tolong", "coba", "cek", "lihat", "liat", "lagi",
        "sekarang", "udah", "sudah", "masih", "ini", "itu", "di", "ke", "sampai", "sampe", "jadi", "ada", "yang", "mac", "macbook", "laptop",
        "nya", "gak", "nggak", "belum", "much", "many", "the", "my", "me", "i", "do", "does", "are", "have", "of", "on", "in", "for", "to",
        "at", "it", "s", "please", "check", "show", "now", "right", "tell", "about", "set", "atur", "a", "still", "there", "can", "you",
        "bisa", "boleh", "aja", "saja", "dulu", "semua", "all", "up", "banyak", "kah", "hari", "today", "minggu", "week", "weekly", "current",
    ])
    private static let quotaWords: Set<String> = ["kuota", "kuotanya", "quota", "quotas", "usage", "token", "tokens", "jatah"]
    private static let leftWords: Set<String> = ["sisa", "sisanya", "tinggal", "habis", "left", "remaining", "limit", "limits", "reset", "kapan", "when", "pakai", "used"]
    private static let toolWords: Set<String> = ["claude", "codex", "agent", "agents", "ai"]
    private static let chargeWords: Set<String> = ["cas", "ngecas", "casan", "charge", "charging", "charger", "isi"]
    private static let batteryWords: Set<String> = chargeWords.subtracting(["isi"]).union(["baterai", "batre", "batere", "baterainya", "battery"])
    private static let limitWords: Set<String> = ["batas", "batasi", "batasin", "limit", "potong", "stop", "berhenti", "cap"]
    private static let fullWords: Set<String> = ["penuh", "penuhi", "penuhin", "full", "fully", "isi"]
    private static let detailWords: Set<String> = ["persen", "percent", "level", "suhu", "temperature", "sisa", "left", "health", "kesehatan"]
    private static let junkWords: Set<String> = ["sampah", "sampahnya", "junk", "trash", "cache", "disk", "storage", "penyimpanan"]
    private static let sweepWords: Set<String> = ["bersihin", "bersihkan", "bersih", "hapus", "hapusin", "sapu", "kuras", "clean", "cleanup", "delete", "remove", "sweep"]
    private static let placeWords: Set<String> = ["ruang", "kosong", "space", "free", "penuh", "full", "size", "ukuran", "besar", "big", "gb"]
    private static let greetingWords: Set<String> = ["halo", "hai", "hi", "hey", "hello", "hei", "pagi", "siang", "sore", "malam", "p"]
    private static let friendlyWords: Set<String> = ["kamu", "there", "bro", "awet", "oyen", "kucing", "semua", "apa", "kabar"]
    private static let tricks: [String: Trick] = [
        "lompat": .hop, "loncat": .hop, "jump": .hop, "hop": .hop, "joget": .hop, "nari": .hop, "dance": .hop,
        "duduk": .sit, "sit": .sit, "sit down": .sit, "tidur": .nap, "tidur dulu": .nap, "sleep": .nap, "nap": .nap,
        "jalan": .walk, "jalan jalan": .walk, "walk": .walk, "ayo jalan": .walk,
    ]
}
