import SwiftUI
import CoreImage.CIFilterBuiltins

struct AppItem: Codable, Identifiable, Hashable {
    var id: Int
    var name: String
    var icon: String
    var seller: String
}

struct HistoryItem: Codable, Identifiable {
    var id = UUID()
    var appName: String
    var date: Date
    var appleID: String
}

final class Store: ObservableObject {
    @Published var apps: [AppItem] { didSet { save() } }
    @Published var history: [HistoryItem] { didSet { save() } }
    @Published var appleID: String { didSet { save() } }
    @Published var country: String { didSet { save() } }

    init() {
        let d = UserDefaults.standard
        apps = (try? JSONDecoder().decode([AppItem].self, from: d.data(forKey: "apps") ?? Data())) ?? []
        history = (try? JSONDecoder().decode([HistoryItem].self, from: d.data(forKey: "history") ?? Data())) ?? []
        appleID = d.string(forKey: "appleID") ?? ""
        country = d.string(forKey: "country") ?? "ru"
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(apps), forKey: "apps")
        d.set(try? JSONEncoder().encode(history), forKey: "history")
        d.set(appleID, forKey: "appleID")
        d.set(country, forKey: "country")
    }

    func link(for app: AppItem) -> String {
        "https://apps.apple.com/\(country)/app/id\(app.id)"
    }
}

// iTunes Search API
struct SearchResponse: Decodable { let results: [SearchResult] }
struct SearchResult: Decodable {
    let trackId: Int
    let trackName: String
    let artworkUrl100: String
    let sellerName: String
    var item: AppItem { AppItem(id: trackId, name: trackName, icon: artworkUrl100, seller: sellerName) }
}

func searchApps(term: String, country: String) async -> [AppItem] {
    var c = URLComponents(string: "https://itunes.apple.com/search")!
    c.queryItems = [
        .init(name: "term", value: term),
        .init(name: "entity", value: "software"),
        .init(name: "country", value: country),
        .init(name: "limit", value: "25")
    ]
    guard let url = c.url,
          let (data, _) = try? await URLSession.shared.data(from: url),
          let r = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return [] }
    return r.results.map(\.item)
}

func makeQR(_ string: String) -> UIImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(string.utf8)
    f.correctionLevel = "M"
    guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
          let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
    return UIImage(cgImage: cg)
}
