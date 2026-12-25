import SwiftUI
import NetworkExtension
import PhotosUI

@main struct MoggVPNApp: App {
    var body: some Scene { WindowGroup { Home().preferredColorScheme(.dark) } }
}

struct Home: View {
    @StateObject private var client = Client()
    @State private var photo: PhotosPickerItem?
    @State private var qrError = false
    @State private var readingQR = false
    @State private var adding = false
    @State private var input = ""
    @State private var removing: Feed?
    @Environment(\.scenePhase) private var phase
    @StateObject private var latency = Latency()
    @State private var details: Feed?
    @State private var refreshing = Set<UUID>()
    @AppStorage("volumeUnit") private var unit = "auto"
    private var locked: Bool { client.active || client.busy }
    private var connected: Bool { client.status == .connected }
    private var accent: Color { connected ? Style.green : Style.ice }
    var label: String {
        switch client.status {
        case .connected: return "Подключено"
        case .connecting, .reasserting: return "Подключение…"
        case .disconnecting: return "Отключение…"
        default: return "Отключено"
        }
    }
    var body: some View {
        NavigationStack {
            GeometryReader { area in
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        BrandMark().frame(width: 32, height: 28)
                        (Text("Mogg").foregroundColor(.white) + Text("VPN").foregroundColor(Style.ice))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Spacer()
                        if client.busy { ProgressView() }
                        Button { adding = true } label: {
                            Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                                .frame(width: 40,height: 40).background(.white.opacity(0.09), in: Circle())
                        }.accessibilityLabel("Добавить подписку").disabled(locked)
                    }.padding(.horizontal, 22).padding(.vertical, 10)
                    if area.size.width >= 720 {
                        HStack(spacing: 0) {
                            ScrollView {
                                controls.frame(maxWidth: .infinity)
                                    .padding(.top, max(0, (area.size.height - 480) / 2))
                                    .padding(.horizontal, 20)
                            }.frame(width: min(415, area.size.width * 0.42))
                            Divider()
                            ScrollView { profiles.frame(maxWidth: 720).padding(20) }
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: 24) {
                                controls
                                if !client.feeds.isEmpty { profiles }
                            }
                            .frame(maxWidth: 570).padding(.horizontal, 16).padding(.bottom, 30)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .background {
                ZStack {
                    Color(red: 0.027, green: 0.043, blue: 0.086)
                    RadialGradient(colors: [accent.opacity(0.13), .clear], center: .top, startRadius: 0, endRadius: 520)
                }.ignoresSafeArea()
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $details) { feed in
                PlanDetails(feed: feed, unit: $unit).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    Form {
                        Section("HTTPS-подписка, список или ссылка сервера") {
                            TextEditor(text: $input).frame(minHeight: 125).autocorrectionDisabled().textInputAutocapitalization(.never)
                            PhotosPicker(selection: $photo, matching: .images) {
                                Label("QR-код из фото", systemImage: "qrcode")
                            }
                            .disabled(readingQR)
                            .onChange(of: photo) { item in
                                guard let item else { return }
                                qrError = false
                                readingQR = true
                                Task {
                                    defer { readingQR = false; photo = nil }
                                    guard let data = try? await item.loadTransferable(type: Data.self),
                                          let decoded = await QRReader.read(data) else {
                                        qrError = true
                                        return
                                    }
                                    if adding { input = decoded }
                                }
                            }
                            if readingQR { ProgressView() }
                            if qrError { Text("QR-код не найден. Выберите другое фото.").foregroundColor(.orange) }
                            PasteButton(payloadType: String.self) { input = $0.joined(separator: "\n") }
                        }
                        Text("VLESS · VMess · Trojan · Shadowsocks\nДобавляйте только доверенные источники. Для DNS используется Cloudflare.")
                        Button("Импортировать") {
                            let text = input
                            input = ""
                            adding = false
                            Task { await client.add(text) }
                        }.disabled(input.isEmpty || readingQR)
                    }
                    .navigationTitle("Новая подписка")
                    .toolbar { Button("Отмена") { adding = false } }
                }.onDisappear { input = ""; qrError = false }
            }
            .alert("MoggVPN", isPresented: Binding(get: { !client.error.isEmpty }, set: { _ in client.error = "" })) {
                Button("OK") {}
            } message: { Text(client.error) }
            .confirmationDialog("Удалить подписку и её серверы?", isPresented: Binding(get: { removing != nil }, set: { _ in removing = nil }), presenting: removing) { item in
                Button("Удалить", role: .destructive) {
                    do { try client.save(client.feeds.filter { $0.id != item.id }) }
                    catch { client.error = "Не удалось сохранить изменения" }
                }
            }
        }
        .tint(Style.ice)
        .onChange(of: client.active) { _ in latency.reset() }
        .onChange(of: client.feeds.map(\.links)) { _ in latency.reset() }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in client.sync() }
        .task { await client.setup(); await client.refreshIfNeeded() }
        .onChange(of: phase) { value in
            if value == .active { client.sync(); Task { await client.refreshIfNeeded() } }
        }
    }

    private var controls: some View {
        VStack(spacing: 11) {
            PowerButton(color: accent, connected: connected, pending: client.active && !connected) {
                Task { await client.toggle() }
            }
            .disabled(client.busy || (!client.active && client.selected.isEmpty))
            .padding(.top, 8)
            HStack(spacing: 8) {
                Circle().fill(client.active ? accent : Color.secondary).frame(width: 7,height: 7)
                Text(label).font(.system(size: 23, weight: .bold, design: .rounded))
            }
            if !client.selected.isEmpty {
                HStack(spacing: 7) {
                    Text(Feed.name(client.selected)).lineLimit(1)
                    PingButton(latency: latency, link: client.selected)
                }.font(.subheadline).foregroundStyle(.secondary)
            }
            if !client.lastFailure.isEmpty && !client.active {
                Text(client.lastFailure).font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).foregroundColor(.orange).padding(12)
                    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
            if !client.refreshNotice.isEmpty {
                Text(client.refreshNotice).font(.footnote).foregroundColor(.orange)
            }
            if client.feeds.isEmpty {
                Text("Добавьте ссылку от провайдера или выберите снимок с QR-кодом.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).font(.subheadline)
                Button { adding = true } label: {
                    Label("Добавить подписку", systemImage: "plus").font(.headline).padding(6)
                }.buttonStyle(.borderedProminent).foregroundColor(.black).disabled(locked)
            } else if client.active {
                Text("Чтобы сменить сервер, отключите VPN.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var profiles: some View {
        LazyVStack(alignment: .leading, spacing: 15) {
            if client.feeds.isEmpty {
                Label("Здесь появятся серверы", systemImage: "network").foregroundStyle(.secondary)
            }
            ForEach(client.feeds) { feed in section(feed) }
            if !client.feeds.isEmpty {
                Text(client.active ? "Пинг измеряется через VPN." : "Пинг показывает время TCP-подключения к серверу.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
    }

    func section(_ feed: Feed) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(feed.displayName).font(.headline).lineLimit(1)
                Spacer()
                if feed.source != nil {
                    Button {
                        refreshing.insert(feed.id)
                        Task { await client.refresh(feed); refreshing.remove(feed.id) }
                    } label: {
                        if refreshing.contains(feed.id) { ProgressView() }
                        else { Image(systemName: "arrow.clockwise").frame(width: 38, height: 40) }
                    }.disabled(client.busy || refreshing.contains(feed.id)).accessibilityLabel("Обновить подписку")
                }
                Menu {
                    if feed.source != nil {
                        Button { details = feed } label: { Label("Данные тарифа", systemImage: "chart.bar") }
                    }
                    Button(role: .destructive) { removing = feed } label: {
                        Label("Удалить подписку", systemImage: "trash")
                    }.disabled(locked)
                } label: { Image(systemName: "ellipsis").frame(width: 34,height: 40) }
                .accessibilityLabel("Действия с подпиской")
            }.padding(.horizontal, 16).padding(.top, 6)
            if feed.source != nil {
                Button { details = feed } label: {
                    PlanPanel(plan: feed.plan, unit: unit)
                }.buttonStyle(.plain).padding(.horizontal, 14).padding(.top, 6)
            }
            HStack {
                Text("Серверы · \(feed.links.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { latency.measure(feed.links) } label: {
                    Label("Пинг всех", systemImage: "waveform.path.ecg").font(.subheadline.weight(.medium))
                        .frame(minHeight: 40)
                }.disabled(latency.checking)
            }.padding(.horizontal, 16).padding(.top, 7)
            ForEach(feed.links, id: \.self) { link in
                let selected = client.selected == link
                HStack(spacing: 6) {
                    Button { client.choose(link) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 19)).foregroundColor(selected ? accent : .white.opacity(0.25))
                            VStack(alignment: .leading,spacing: 4) {
                                Text(Feed.name(link)).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    .foregroundColor(.white)
                                Text(String(link.prefix { $0 != ":" }).uppercased())
                                    .font(.system(size: 10,weight: .bold,design: .rounded))
                                    .tracking(0.9).foregroundColor(.secondary)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle()).frame(minHeight: 50)
                    }.buttonStyle(.plain).disabled(locked)
                    PingButton(latency: latency, link: link)
                }
                .padding(.vertical, 5).padding(.horizontal, 10)
                .background(selected ? accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(selected ? accent.opacity(0.27) : .clear))
                .padding(.horizontal, 7).padding(.vertical, 2)
            }
        }.padding(.bottom, 7)
        .background(Style.panel, in: RoundedRectangle(cornerRadius: 23))
        .overlay(RoundedRectangle(cornerRadius: 23).stroke(.white.opacity(0.075)))
    }
}
