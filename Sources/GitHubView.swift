import SwiftUI
import UniformTypeIdentifiers

struct GitHubView: View {
    @EnvironmentObject var store: Store
    @State private var repos: [GHRepo] = []
    @State private var status = ""
    @State private var busy = false
    @State private var importing = false

    static let types: [UTType] = {
        var t: [UTType] = [.item, .data, .content, .archive, .zip]
        if let ipa = UTType(filenameExtension: "ipa") { t.append(ipa) }
        if let ipa2 = UTType("com.apple.itunes.ipa") { t.append(ipa2) }
        return t
    }()

    var ready: Bool { !store.ghToken.isEmpty && !store.ghRepo.isEmpty && !busy }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text("Токен GitHub"), footer: Text("github.com → Settings → Developer settings → Personal access tokens (classic), галочка «repo».")) {
                    SecureField("ghp_…", text: $store.ghToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Загрузить мои репозитории") { Task { await loadRepos() } }
                        .disabled(store.ghToken.isEmpty || busy)
                }
                if !repos.isEmpty {
                    Section("Выбери репозиторий (должен быть публичным)") {
                        ForEach(repos) { r in
                            Button {
                                store.ghRepo = r.full_name
                                store.ghBranch = r.default_branch
                                status = r.isPrivate ? "⚠️ Приватный репозиторий не подойдёт: iOS не скачает manifest. Выбери публичный." : ""
                            } label: {
                                HStack {
                                    Image(systemName: r.isPrivate ? "lock" : "globe")
                                    Text(r.full_name).foregroundColor(.primary)
                                    Spacer()
                                    if store.ghRepo == r.full_name { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                } else if !store.ghRepo.isEmpty {
                    Section("Репозиторий") { Text(store.ghRepo + " · " + store.ghBranch) }
                }
                Section("IPA") {
                    Button("Выбрать .ipa и загрузить") { importing = true }.disabled(!ready)
                    Button("Подобрать приложения из репозитория") { Task { await sync() } }.disabled(!ready)
                    if busy { ProgressView() }
                    if !status.isEmpty { Text(status).font(.footnote) }
                }
            }
            .navigationTitle("GitHub")
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { res in
                switch res {
                case .success(let url): Task { await upload(url) }
                case .failure(let e): status = "Ошибка выбора файла: " + e.localizedDescription
                }
            }
        }
    }

    func loadRepos() async {
        busy = true; defer { busy = false }
        do { repos = try await GH.repos(token: store.ghToken); status = "Найдено репозиториев: \(repos.count)" }
        catch { status = error.localizedDescription }
    }

    func upload(_ url: URL) async {
        busy = true; defer { busy = false }
        do {
            let app = try await GH.upload(fileURL: url, repo: store.ghRepo, branch: store.ghBranch, token: store.ghToken) { s in
                Task { @MainActor in status = s }
            }
            store.apps.removeAll { $0.id == app.id }
            store.apps.append(app)
            status = "Готово: «\(app.name)» добавлено во вкладку «Приложения»"
        } catch { status = "Ошибка: " + error.localizedDescription }
    }

    func sync() async {
        busy = true; defer { busy = false }
        do {
            let found = try await GH.sync(repo: store.ghRepo, branch: store.ghBranch, token: store.ghToken)
            var added = 0
            for a in found where !store.apps.contains(where: { $0.id == a.id }) { store.apps.append(a); added += 1 }
            status = "Найдено: \(found.count), добавлено новых: \(added)"
        } catch { status = "Ошибка: " + error.localizedDescription }
    }
}
