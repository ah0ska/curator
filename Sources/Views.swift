import SwiftUI

struct IconView: View {
    let url: String
    var body: some View {
        AsyncImage(url: URL(string: url)) { img in img.resizable() } placeholder: { Color.gray.opacity(0.2) }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct AppsView: View {
    @EnvironmentObject var store: Store
    @State private var showSearch = false

    var body: some View {
        NavigationStack {
            Group {
                if store.apps.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "plus.app").font(.system(size: 50)).foregroundColor(.secondary)
                        Text("Добавьте приложения кнопкой «+»").foregroundColor(.secondary)
                    }
                } else {
                    List {
                        ForEach(store.apps) { app in
                            NavigationLink(value: app) {
                                HStack(spacing: 12) {
                                    IconView(url: app.icon)
                                    VStack(alignment: .leading) {
                                        Text(app.name).font(.headline)
                                        Text(app.seller).font(.caption).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { store.apps.remove(atOffsets: $0) }
                    }
                }
            }
            .navigationTitle("Куратор")
            .navigationDestination(for: AppItem.self) { InstallFlowView(app: $0) }
            .toolbar {
                Button { showSearch = true } label: { Image(systemName: "plus") }
            }
            .sheet(isPresented: $showSearch) { SearchView() }
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var results: [AppItem] = []
    @State private var linkText = ""
    @State private var manualName = ""
    @State private var busy = false
    @State private var customName = ""
    @State private var customURL = ""
    @State private var error = ""

    func add(_ app: AppItem) {
        if !store.apps.contains(where: { $0.id == app.id }) { store.apps.append(app) }
        dismiss()
    }

    func addManual() {
        guard let id = extractAppID(linkText) else { error = "Не нашёл ID в ссылке"; return }
        busy = true; error = ""
        Task {
            let found = await lookupApp(id: id, country: store.country)
            busy = false
            if var app = found {
                if !manualName.isEmpty { app.name = manualName }
                add(app)
            } else {
                // удалённое из стора приложение — в API его нет, добавляем вручную
                add(AppItem(id: id, name: manualName.isEmpty ? "Приложение \(id)" : manualName, icon: "", seller: "Удалено из App Store"))
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Удалённое из стора (по ссылке или ID)") {
                    TextField("Ссылка App Store или ID", text: $linkText)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Название (например, Сбербанк)", text: $manualName)
                    Button(busy ? "Ищу…" : "Добавить") { addManual() }.disabled(linkText.isEmpty || busy)
                    if !error.isEmpty { Text(error).foregroundColor(.red).font(.caption) }
                }
                Section("Своя ссылка (TestFlight / itms-services)") {
                    TextField("Название", text: $customName)
                    TextField("https://testflight.apple.com/join/... или itms-services://...", text: $customURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Добавить") {
                        add(AppItem(id: abs(customURL.hashValue), name: customName.isEmpty ? "Приложение" : customName,
                                    icon: "", seller: "Своя ссылка", customLink: customURL))
                    }.disabled(customURL.isEmpty)
                }
                Section("Поиск в App Store") {
                    ForEach(results) { app in
                        Button { add(app) } label: {
                            HStack(spacing: 12) {
                                IconView(url: app.icon)
                                VStack(alignment: .leading) {
                                    Text(app.name).foregroundColor(.primary)
                                    Text(app.seller).font(.caption).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Название в App Store")
            .onSubmit(of: .search) {
                Task { results = await searchApps(term: query, country: store.country) }
            }
            .navigationTitle("Добавить")
            .toolbar { Button("Закрыть") { dismiss() } }
        }
    }
}

struct InstallFlowView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let app: AppItem
    @State private var step = 1

    var firstIsLogin: Bool { store.loginFirst }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 12) {
                    IconView(url: app.icon)
                    Text(app.name).font(.title3.bold())
                    Spacer()
                }
                if (step == 1) == firstIsLogin { stepLogin } else { stepQR }
            }
            .padding()
        }
        .navigationTitle("Шаг \(step) из 2")
        .navigationBarTitleDisplayMode(.inline)
    }

    var stepQR: some View {
        VStack(spacing: 16) {
            Text("Покажите QR-код клиенту. Он сканирует камерой и нажимает «Загрузить»/«Установить» (облачко из «Покупок»).")
                .multilineTextAlignment(.center).foregroundColor(.secondary)
            if let img = makeQR(store.link(for: app)) {
                Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 280).padding(12).background(Color.white).cornerRadius(16)
            }
            Text(store.link(for: app)).font(.caption2).foregroundColor(.secondary)
            if step == 1 {
                nextButton
            } else {
                confirmButton
            }
        }
    }

    var stepLogin: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 54)).foregroundColor(.blue)
            Text("Войдите в App Store под нужным Apple ID").font(.title3.bold()).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 8) {
                Text("Apple ID:").font(.caption).foregroundColor(.secondary)
                Text(store.appleID.isEmpty ? "не задан (Настройки)" : store.appleID)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
            .background(Color(.secondarySystemBackground)).cornerRadius(12)
            Text("Настройки → [имя] → Контент и покупки (или в App Store: профиль → выйти/войти). Не входить в iCloud!")
                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            if step == 1 {
                nextButton
            } else {
                confirmButton
            }
        }
    }

    var nextButton: some View {
        Button { withAnimation { step = 2 } } label: {
            Text("Дальше").frame(maxWidth: .infinity).padding().background(Color.blue)
                .foregroundColor(.white).cornerRadius(12)
        }
    }

    var confirmButton: some View {
        VStack(spacing: 12) {
            Text("Когда приложение установится — нажмите «Подтвердить».")
                .foregroundColor(.secondary).multilineTextAlignment(.center)
            Button {
                store.history.insert(HistoryItem(appName: app.name, date: Date(), appleID: store.appleID), at: 0)
                dismiss()
            } label: {
                Text("Установилось — подтвердить").frame(maxWidth: .infinity).padding()
                    .background(Color.green).foregroundColor(.white).cornerRadius(12)
            }
            Button("Назад") { withAnimation { step = 1 } }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.history) { h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.appName).font(.headline)
                        Text(h.date.formatted(date: .abbreviated, time: .shortened)
                             + (h.appleID.isEmpty ? "" : " · \(h.appleID)"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                .onDelete { store.history.remove(atOffsets: $0) }
            }
            .overlay { if store.history.isEmpty { Text("Пока пусто").foregroundColor(.secondary) } }
            .navigationTitle("История")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            Form {
                Section("Apple ID для входа") {
                    TextField("email@example.com", text: $store.appleID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Порядок") {
                    Toggle("Сначала вход в Apple ID, потом QR", isOn: $store.loginFirst)
                }
                Section("Регион App Store (код страны)") {
                    TextField("ru", text: $store.country)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .navigationTitle("Настройки")
        }
    }
}
