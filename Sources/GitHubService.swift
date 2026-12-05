import Foundation
import Compression

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

struct GHRepo: Decodable, Identifiable, Hashable {
    let id: Int
    let full_name: String
    let isPrivate: Bool
    let default_branch: String
    enum CodingKeys: String, CodingKey {
        case id, full_name, default_branch
        case isPrivate = "private"
    }
}

struct IPAInfo {
    var name: String
    var bundleID: String
    var version: String

    /// Читает Payload/*.app/Info.plist прямо из .ipa (zip)
    static func read(url: URL) throws -> IPAInfo {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let n = data.count
        guard n > 22 else { throw AppError("Файл слишком маленький") }
        func u16(_ o: Int) -> Int { Int(data[o]) | (Int(data[o + 1]) << 8) }
        func u32(_ o: Int) -> Int { u16(o) | (u16(o + 2) << 16) }

        var eocd = -1
        var i = n - 22
        while i >= max(0, n - 70000) {
            if data[i] == 0x50, data[i + 1] == 0x4b, data[i + 2] == 5, data[i + 3] == 6 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw AppError("Это не .ipa (не найден zip-каталог)") }
        let count = u16(eocd + 10)
        var off = u32(eocd + 16)

        for _ in 0..<count {
            guard off + 46 <= n, u32(off) == 0x02014b50 else { break }
            let method = u16(off + 10)
            let cs = u32(off + 20)
            let us = u32(off + 24)
            let nl = u16(off + 28), el = u16(off + 30), cl = u16(off + 32)
            let lo = u32(off + 42)
            let name = String(data: data.subdata(in: (off + 46)..<(off + 46 + nl)), encoding: .utf8) ?? ""
            off += 46 + nl + el + cl

            let parts = name.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" else { continue }

            let l2n = u16(lo + 26), l2e = u16(lo + 28)
            let ds = lo + 30 + l2n + l2e
            let comp = data.subdata(in: ds..<(ds + cs))
            var plistData = Data()
            if method == 0 {
                plistData = comp
            } else if method == 8 {
                var out = [UInt8](repeating: 0, count: us)
                let written = comp.withUnsafeBytes { raw -> Int in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(&out, us, base, cs, nil, COMPRESSION_ZLIB)
                }
                guard written > 0 else { throw AppError("Не удалось распаковать Info.plist") }
                plistData = Data(out.prefix(written))
            } else { throw AppError("Неподдерживаемое сжатие в .ipa") }

            guard let dict = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
                  let bid = dict["CFBundleIdentifier"] as? String else { throw AppError("В Info.plist нет bundle id") }
            let title = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String) ?? bid
            let ver = (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String) ?? "1.0"
            return IPAInfo(name: title, bundleID: bid, version: ver)
        }
        throw AppError("Info.plist не найден — проверь, что это настоящий .ipa")
    }
}

enum GH {
    static func request(_ url: String, token: String, method: String = "GET", json: Any? = nil) async throws -> (Data, Int) {
        guard let u = URL(string: url) else { throw AppError("Плохой URL") }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let json {
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func repos(token: String) async throws -> [GHRepo] {
        let (d, code) = try await request("https://api.github.com/user/repos?per_page=100&sort=pushed", token: token)
        guard code == 200 else { throw AppError("GitHub ответил \(code). Проверь токен.") }
        return try JSONDecoder().decode([GHRepo].self, from: d)
    }

    static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func manifest(ipaURL: String, info: IPAInfo) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>items</key><array><dict>
        <key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>\(escapeXML(ipaURL))</string></dict></array>
        <key>metadata</key><dict>
        <key>bundle-identifier</key><string>\(escapeXML(info.bundleID))</string>
        <key>bundle-version</key><string>\(escapeXML(info.version))</string>
        <key>kind</key><string>software</string>
        <key>title</key><string>\(escapeXML(info.name))</string>
        </dict></dict></array></dict></plist>
        """
    }

    static func installLink(repo: String, branch: String, tag: String) -> String {
        let raw = "https://raw.githubusercontent.com/\(repo)/\(branch)/manifests/\(tag).plist"
        return "itms-services://?action=download-manifest&url=\(raw)"
    }

    /// Загружает .ipa в Release, кладёт manifest.plist в репо, возвращает готовое приложение
    static func upload(fileURL: URL, repo: String, branch: String, token: String, status: @escaping (String) -> Void) async throws -> AppItem {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        status("Читаю .ipa…")
        let info = try IPAInfo.read(url: fileURL)
        let stamp = Int(Date().timeIntervalSince1970)
        let tag = "ipa-\(stamp)"
        let safe = (info.bundleID + "-" + info.version).replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let fileName = safe + ".ipa"
        let ipaURL = "https://github.com/\(repo)/releases/download/\(tag)/\(fileName)"

        status("Создаю manifest в репозитории…")
        let mf = manifest(ipaURL: ipaURL, info: info)
        let (_, c1) = try await request("https://api.github.com/repos/\(repo)/contents/manifests/\(tag).plist", token: token, method: "PUT",
            json: ["message": "Add \(info.name) \(info.version)", "content": Data(mf.utf8).base64EncodedString(), "branch": branch])
        guard c1 == 201 || c1 == 200 else { throw AppError("Не удалось записать manifest (код \(c1)). Нужны права repo у токена.") }

        status("Создаю релиз…")
        let (rd, c2) = try await request("https://api.github.com/repos/\(repo)/releases", token: token, method: "POST",
            json: ["tag_name": tag, "name": "\(info.name) \(info.version)", "target_commitish": branch])
        guard c2 == 201, let rj = try JSONSerialization.jsonObject(with: rd) as? [String: Any], let rid = rj["id"] as? Int
        else { throw AppError("Не удалось создать релиз (код \(c2))") }

        status("Загружаю .ipa (может занять время)…")
        let q = fileName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? fileName
        var req = URLRequest(url: URL(string: "https://uploads.github.com/repos/\(repo)/releases/\(rid)/assets?name=\(q)")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 3600
        let (_, resp) = try await URLSession.shared.upload(for: req, fromFile: fileURL)
        let c3 = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard c3 == 201 else { throw AppError("Загрузка .ipa не удалась (код \(c3))") }

        return AppItem(id: stamp, name: info.name, icon: "", seller: "GitHub · \(info.version)",
                       customLink: installLink(repo: repo, branch: branch, tag: tag))
    }

    /// Подбирает приложения из manifests/ выбранного репо
    static func sync(repo: String, branch: String, token: String) async throws -> [AppItem] {
        let (d, code) = try await request("https://api.github.com/repos/\(repo)/contents/manifests?ref=\(branch)", token: token)
        if code == 404 { return [] }
        guard code == 200, let arr = try JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw AppError("Не удалось прочитать репозиторий (код \(code))") }
        var out: [AppItem] = []
        for f in arr {
            guard let name = f["name"] as? String, name.hasSuffix(".plist"), let dl = f["download_url"] as? String, let u = URL(string: dl),
                  let (pd, _) = try? await URLSession.shared.data(from: u),
                  let p = try? PropertyListSerialization.propertyList(from: pd, options: [], format: nil) as? [String: Any],
                  let item = (p["items"] as? [[String: Any]])?.first, let meta = item["metadata"] as? [String: Any] else { continue }
            let tag = String(name.dropLast(6))
            let id = Int(tag.replacingOccurrences(of: "ipa-", with: "")) ?? abs(tag.hashValue)
            out.append(AppItem(id: id, name: (meta["title"] as? String) ?? tag,
                               icon: "", seller: "GitHub · \((meta["bundle-version"] as? String) ?? "")",
                               customLink: installLink(repo: repo, branch: branch, tag: tag)))
        }
        return out
    }
}
