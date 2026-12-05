import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

struct GitHubView: View {
    @EnvironmentObject var store: Store
    @State private var repos: [GHRepo] = []
    @State private var status = ""
    @State private var busy = false
    @State private var importing = false
    @State private var localFiles: [URL] = []
    @State private var iconMode: IconMode = .original
    @State private var pickerItem: PhotosPickerItem?
    @State private var customImage: UIImage?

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
                Section(header: Text("Иконка на карточке установки"), footer: Text("Влияет на окно установки и список в Кураторе. Иконка на рабочем столе берётся из самого .ipa.")) {
                    Picker("Иконка", selection: $iconMode) {
                        Text("Из приложения").tag(IconMode.original)
                        Text("Своя").tag(IconMode.custom)
                        Text("Без").tag(IconMode.none)
                    }.pickerStyle(.segmented)
                    if iconMode == .custom {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            HStack {
                                Text(customImage == nil ? "Выбрать картинку" : "Сменить картинку")
                                Spacer()
                                if let img = customImage {
                                    Image(uiImage: img).resizable().frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                }
                Section(header: Text("Файлы из папки «Куратор»"), footer: Text("Файлы → На iPhone → Куратор: закинь туда .ipa (или .zip с папкой Payload), потом обнови список.")) {
                    ForEach(localFiles, id: \.self) { f in
                        Button(f.lastPathComponent) { Task { await upload(f) } }.disabled(!ready)
                    }
                    Button("Обновить список") { refreshLocal() }
                }
                Section("IPA") {
                    Button("Выбрать .ipa и загрузить") { importing = true }.disabled(!ready)
                    Button("Подобрать приложения из репозитория") { Task { await sync() } }.disabled(!ready)
                    if busy { ProgressView() }
                    if !status.isEmpty { Text(status).font(.footnote) }
                }
            }
            .navigationTitle("GitHub")
            .sheet(isPresented: $importing) {
                DocumentPicker { url in importing = false; Task { await upload(url) } }
                    .ignoresSafeArea()
            }
            .onAppear { refreshLocal() }
            .onChange(of: pickerItem) { item in
                Task {
                    if let d = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: d) { customImage = img }
                }
            }
            .onReceive(store.$pendingURL.compactMap { $0 }) { url in
                store.pendingURL = nil
                if ready { Task { await upload(url) } }
                else { status = "Сначала введи токен и выбери репозиторий, потом открой файл снова" }
            }
        }
    }

    func refreshLocal() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? []
        localFiles = items.filter { ["ipa", "zip"].contains($0.pathExtension.lowercased()) }
    }

    func loadRepos() async {
        busy = true; defer { busy = false }
        do { repos = try await GH.repos(token: store.ghToken); status = "Найдено репозиториев: \(repos.count)" }
        catch { status = error.localizedDescription }
    }

    func upload(_ url: URL) async {
        if iconMode == .custom && customImage == nil { status = "Выбери картинку для иконки или переключись на «Из приложения»"; return }
        busy = true; defer { busy = false }
        do {
            let app = try await GH.upload(fileURL: url, repo: store.ghRepo, branch: store.ghBranch, token: store.ghToken, iconMode: iconMode, customIcon: customImage) { s in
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


struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        p.delegate = context.coordinator
        p.allowsMultipleSelection = false
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(_ f: @escaping (URL) -> Void) { onPick = f }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
