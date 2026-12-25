import SwiftUI

enum Style {
    static let ice = Color(red: 0.39, green: 0.82, blue: 1.0)
    static let green = Color(red: 0.31, green: 0.93, blue: 0.72)
    static let panel = Color(red: 0.068, green: 0.095, blue: 0.152)
}

struct BrandMark: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                p.move(to: CGPoint(x: 0.08*w, y: 0.81*h))
                p.addLine(to: CGPoint(x: 0.30*w, y: 0.19*h))
                p.addLine(to: CGPoint(x: 0.50*w, y: 0.65*h))
                p.addLine(to: CGPoint(x: 0.70*w, y: 0.19*h))
                p.addLine(to: CGPoint(x: 0.92*w, y: 0.81*h))
            }.stroke(LinearGradient(colors: [Style.green, Style.ice, Color.indigo],
                                    startPoint: .leading, endPoint: .trailing),
                     style: StrokeStyle(lineWidth: w * 0.16, lineCap: .round, lineJoin: .round))
        }
    }
}

struct PowerButton: View {
    let color: Color
    let connected: Bool
    let pending: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RadialGradient(colors: [color.opacity(0.26), .clear], center: .center, startRadius: 28, endRadius: 103))
                Circle().stroke(color.opacity(0.36), style: StrokeStyle(lineWidth: 5, dash: [1.4, 6.5]))
                    .frame(width: 176, height: 176)
                Circle().stroke(color.opacity(0.15), lineWidth: 1).frame(width: 154, height: 154)
                Circle().fill(LinearGradient(colors: connected ? [color, Style.ice] : [Color(red: 0.105, green: 0.20, blue: 0.31), Style.panel],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().stroke(color.opacity(0.7), lineWidth: 1.8))
                    .frame(width: 134, height: 134)
                    .shadow(color: color.opacity(connected ? 0.4 : 0.15), radius: 19)
                if pending && !reduceMotion {
                    ProgressView().tint(color).scaleEffect(1.7)
                } else {
                    Image(systemName: "power").font(.system(size: 48, weight: .medium, design: .rounded))
                        .foregroundColor(connected ? Style.panel : color)
                }
            }.frame(width: 196, height: 196)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: connected)
        }.buttonStyle(.plain)
        .accessibilityLabel(connected || pending ? "Отключить VPN" : "Подключить VPN")
    }
}

struct PingButton: View {
    @ObservedObject var latency: Latency
    let link: String
    var body: some View {
        Button { latency.measure([link]) } label: {
            Group {
                switch latency.readings[link] {
                case .loading: ProgressView().controlSize(.small)
                case .value(let ms):
                    Text("\(ms) мс").foregroundColor(ms < 120 ? Style.green : (ms < 260 ? .yellow : .orange))
                case .failed: Text("Нет ответа").foregroundColor(.orange)
                case .unsupported: Text("Нет адреса").foregroundColor(.secondary)
                case nil: Label("Пинг", systemImage: "waveform.path.ecg").foregroundColor(Style.ice)
                }
            }.font(.caption.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 9).frame(minWidth: 64, minHeight: 29)
                .background(.white.opacity(0.06), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(latency.checking)
        .accessibilityHint("Измерить задержку TCP для этого сервера")
    }
}

struct PlanPanel: View {
    let plan: Plan?
    let unit: String

    private func metric(_ key: String, _ symbol: String, _ value: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(key, systemImage: symbol).font(.caption).foregroundColor(.secondary)
            Text(value).font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundColor(warn ? .orange : .white)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(spacing: 13) {
                HStack(spacing: 14) {
                    metric("Осталось", "arrow.up.arrow.down", plan?.balance(unit) ?? "Нет данных", warn: plan?.remaining == 0)
                    Divider().frame(height: 32)
                    metric("Срок", "hourglass", plan?.left(at: context.date) ?? "Нет данных",
                           warn: (plan?.expiryDate?.timeIntervalSince(context.date) ?? .infinity) <= 86400)
                }
                if let fraction = plan?.fraction {
                    ProgressView(value: fraction).tint(fraction < 0.1 ? .orange : Style.ice)
                }
            }.padding(14).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
        }
    }
}

struct PlanDetails: View {
    let feed: Feed
    @Binding var unit: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if let plan = feed.plan {
                    Section(feed.displayName) {
                        LabeledContent("Осталось", value: plan.balance(unit))
                        LabeledContent("Лимит", value: plan.total == 0 ? "Безлимит" : plan.format(plan.total, unit: unit))
                        LabeledContent("Загружено", value: plan.format(plan.download, unit: unit))
                        LabeledContent("Отправлено", value: plan.format(plan.upload, unit: unit))
                        LabeledContent("Действует до", value: plan.expiryDate?.formatted(date: .numeric, time: .shortened) ?? (plan.expires == 0 ? "Бессрочно" : "Нет данных"))
                    }
                    Section {
                        Picker("Единицы", selection: $unit) {
                            Text("Авто").tag("auto")
                            Text("ГБ").tag("decimal")
                            Text("ГиБ").tag("binary")
                        }.pickerStyle(.segmented)
                    } footer: {
                        Text("1 ГБ = 1 000 000 000 байт. 1 ГиБ = 1 073 741 824 байта. В режиме «Авто» приложение выбирает единицы по размеру лимита.")
                    }
                } else {
                    Text("Провайдер не передал данные о тарифе. Попробуйте обновить подписку.")
                }
                Text("Счётчики передаёт провайдер при обновлении подписки. Для получения новых данных нажмите ↻ в карточке.").font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Тариф").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
        }
    }
}
