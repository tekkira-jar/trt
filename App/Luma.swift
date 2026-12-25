import SwiftUI
import NetworkExtension
import PhotosUI

@main struct LumaApp: App {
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
    private let mint = Color(red: 0.39, green: 0.95, blue: 0.79)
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
                if area.size.width >= 720 {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            controls.frame(maxWidth: .infinity)
                                .padding(.top, max(0, (area.size.height - 410) / 2))
                        }.frame(width: min(390, area.size.width * 0.41))
                        Divider()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("Подписки").font(.title2.bold())
                                if client.feeds.isEmpty {
                                    VStack(spacing: 12) {
                                        Image(systemName: "network").font(.largeTitle).foregroundColor(mint)
                                        Text("Нет серверов").font(.headline)
                                        Text("Добавьте ссылку на подписку или список серверов.")
                                            .foregroundColor(.secondary).multilineTextAlignment(.center)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 36)
                                }
                                profiles
                            }.frame(maxWidth: 700, alignment: .leading).padding(24)
                        }.frame(maxWidth: .infinity)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 18) {
                            controls
                            profiles
                        }.frame(maxWidth: 560).padding().frame(maxWidth: .infinity)
                    }
                }
            }
            .background(LinearGradient(colors: [Color(red: 0.04, green: 0.13, blue: 0.16), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("Luma")
            .toolbar {
                Button { adding = true } label: { Label("Добавить", systemImage: "plus.circle") }.disabled(client.active || client.busy)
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
            .alert("Luma", isPresented: Binding(get: { !client.error.isEmpty }, set: { _ in client.error = "" })) {
                Button("OK") {}
            } message: { Text(client.error) }
            .confirmationDialog("Удалить подписку и её серверы?", isPresented: Binding(get: { removing != nil }, set: { _ in removing = nil }), presenting: removing) { item in
                Button("Удалить", role: .destructive) {
                    do { try client.save(client.feeds.filter { $0.id != item.id }) }
                    catch { client.error = "Не удалось сохранить изменения" }
                }
            }
        }
        .tint(mint)
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in client.sync() }
        .task { await client.setup(); await client.refreshIfNeeded() }
        .onChange(of: phase) { value in
            if value == .active { client.sync(); Task { await client.refreshIfNeeded() } }
        }
    }

    private var profiles: some View {
        ForEach(client.feeds) { feed in section(feed) }
    }

    private var controls: some View {
        VStack(spacing: 18) {
            Button { Task { await client.toggle() } } label: {
                Image(systemName: "power")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(client.active ? Color.black : mint)
                    .frame(width: 142, height: 142)
                    .background(client.active ? mint : mint.opacity(0.09), in: Circle())
                    .overlay(Circle().stroke(mint, lineWidth: 2))
                    .padding(12).overlay(Circle().stroke(mint.opacity(0.2)))
                    .shadow(color: mint.opacity(0.26), radius: 25)
            }
            .accessibilityLabel(client.active ? "Отключить VPN" : "Подключить VPN")
            .disabled(client.busy || (!client.active && client.selected.isEmpty))
            .padding(.top, 24)
            VStack(spacing: 6) {
                Text(label).font(.title2.bold())
                Text(client.selected.isEmpty ? (client.active ? "Luma VPN" : "Выберите сервер") : Feed.name(client.selected))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            if !client.lastFailure.isEmpty && !client.active {
                VStack(spacing: 8) {
                    Text(client.lastFailure)
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text("Luma 0.2.1").font(.caption2)
                }
                .foregroundColor(.orange)
                .padding(12)
                .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
            if client.busy { ProgressView() }
            if !client.refreshNotice.isEmpty {
                Text(client.refreshNotice).font(.footnote).foregroundColor(.orange)
            }
            if client.feeds.isEmpty {
                Button { adding = true } label: { Label("Добавить подписку", systemImage: "plus.circle.fill") }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(client.busy || client.active)
            }
        }
    }

    func section(_ feed: Feed) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(feed.source?.host ?? "Вручную").font(.headline)
                Spacer()
                if let url = feed.source {
                    Button { Task { await client.add(url.absoluteString) } } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                }
                Button { removing = feed } label: { Label("Удалить", systemImage: "trash") }
            }.labelStyle(.iconOnly)
            Text(feed.updated.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            if let usage = feed.usage { Text(usage).font(.caption) }
            ForEach(feed.links, id: \.self) { link in
                Divider()
                Button {
                    client.choose(link)
                } label: {
                    HStack {
                        Image(systemName: client.selected == link ? "checkmark.circle.fill" : "circle")
                        Text(Feed.name(link)).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Text(String(link.prefix(while: { $0 != ":" })).uppercased()).font(.caption2.bold())
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }
            }
        }.padding().background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22))
        .disabled(client.active || client.busy)
    }
}
