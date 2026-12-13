//
//  ME72_DriverMarket.swift
//  EusoTrip V2 — Driver · EusoWallet · Market intelligence, from W1XP283a.
//
//  Demand where you are now (loads posted for each truck), how it moved over
//  the week, the hot zones drawn as a grid of days with today ringed, and
//  fuel and oil prices by region. Figures sit in the hero and the drawings,
//  not in tiles.
//
//  Sources: hotZones.getActiveZones (live loads, trucks, ratio and rate per
//  zone), hotZones.getSurgeHistory (hourly loads and trucks per zone, summed
//  per day here), marketIntelligence.getDieselRegionalLatest (EIA and AAA
//  regional prices).
//  Lane watches use marketPricing. Price symbols remain separate.
import SwiftUI

@MainActor
final class MEMarketModel: ObservableObject {
    struct Zone: Decodable, Identifiable, Sendable {
        let id: String
        let name: String?
        let state: String?
        let liveLoads: Double?
        let liveTrucks: Double?
        let liveRatio: Double?
        let liveRate: Double?
        let demandLevel: String?
        let topEquipment: [String]?
    }
    struct Point: Decodable, Sendable { let timestamp: String; let loads: Double?; let trucks: Double? }
    struct Day: Identifiable, Sendable { let id: Date; let ratio: Double? }
    struct Fuel: Decodable, Identifiable {
        let regionCode: String
        let regionName: String?
        let productCode: String
        let priceUsdGal: Double?
        let periodDate: String?
        var id: String { regionCode + productCode }
        private enum K: String, CodingKey { case regionCode, regionName, productCode, priceUsdGal, periodDate }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            regionCode = try c.decode(String.self, forKey: .regionCode)
            regionName = try? c.decode(String.self, forKey: .regionName)
            productCode = try c.decode(String.self, forKey: .productCode)
            priceUsdGal = (try? c.decode(Double.self, forKey: .priceUsdGal)) ?? (try? c.decode(String.self, forKey: .priceUsdGal)).flatMap(Double.init)
            periodDate = try? c.decode(String.self, forKey: .periodDate)
        }
    }
    private struct ZonesOut: Decodable { let zones: [Zone] }
    private struct HistIn: Encodable, Sendable { let zoneId: String; let hours: Int }
    private struct HistOut: Decodable, Sendable { let history: [Point]; let zoneId: String; let scope, state: String?; let available: Bool? }
    private struct FuelOut: Decodable { let rows: [Fuel]; let available: Bool }

    @Published private(set) var zones: [Zone] = []
    @Published private(set) var days: [String: [Day]] = [:]
    @Published private(set) var fuel: [Fuel] = []
    @Published private(set) var loading = true
    @Published private(set) var error: String? = nil
    @Published private(set) var updatedAt: Date? = nil

    nonisolated static let dayCount = 8

    @Published var fuelFailed = false
    @Published var historyFailed = false
    func load() async {
        loading = true
        defer { loading = false }
        do {
            let z: ZonesOut = try await EusoTripAPI.shared.queryNoInput("hotZones.getActiveZones")
            zones = Array(z.zones.prefix(7)); error = nil; updatedAt = Date()
        } catch { self.error = error.eusoUserCopy }
        var d: [String: [Day]] = [:]
        historyFailed = false
        await withTaskGroup(of: (String, [Day]?).self) { g in
            for zone in zones {
                g.addTask {
                    let h: HistOut? = try? await EusoTripAPI.shared.query("hotZones.getSurgeHistory", input: HistIn(zoneId: zone.id, hours: 24 * Self.dayCount))
                    guard let h, h.scope == "state", h.zoneId == zone.id, h.state == zone.state, h.available == true else { return (zone.id, nil) }
                    return (zone.id, Self.byDay(h.history))
                }
            }
            for await (id, v) in g { if let v { d[id] = v } else { historyFailed = true; d[id] = Self.byDay([]) } }
        }
        days = d.filter { id, _ in zones.contains { $0.id == id } }
        if let f: FuelOut = try? await EusoTripAPI.shared.queryNoInput("marketIntelligence.getDieselRegionalLatest"), f.available { fuel = f.rows; fuelFailed = false } else { fuelFailed = true }
    }

    /// Sums each day's hourly loads and trucks, then divides. A day with no
    /// trucks has no ratio.
    nonisolated static func byDay(_ pts: [Point]) -> [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var sums: [Date: (Double, Double)] = [:]
        for p in pts {
            guard let t = LSFormatShim.date(p.timestamp) else { continue }
            let k = cal.startOfDay(for: t)
            let s = sums[k] ?? (0, 0)
            sums[k] = (s.0 + (p.loads ?? 0), s.1 + (p.trucks ?? 0))
        }
        return (0..<dayCount).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: today) ?? today
            let s = sums[day]
            return Day(id: day, ratio: s.flatMap { $0.1 > 0 ? $0.0 / $0.1 : nil })
        }
    }

    func diesel(for state: String?) -> Fuel? {
        guard !fuelFailed, let state, state.count == 2 else { return nil }
        return fuel.first {
            $0.regionCode.uppercased() == state.uppercased() &&
            ["AAA_DIESEL", "EPD2D", "DIESEL"].contains($0.productCode.uppercased()) &&
            ($0.priceUsdGal ?? 0) > 0
        }
    }

    func weekAgo(_ z: Zone) -> Double? { days[z.id]?.first?.ratio }
}

/// Date parsing usable off the main actor.
enum LSFormatShim {
    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

struct MEMarketScreen: View {
    let theme: Theme.Palette
    var body: some View {
        Shell(theme: theme) { MEMarket() } nav: {
            driverMeHubNav()
        }
    }
}

struct MEMarket: View {
    @EnvironmentObject private var session: EusoTripSession
    var body: some View {
        if let owner = session.authenticatedScope, owner.role.uppercased() == "DRIVER", owner.companyID?.isEmpty == false {
            DriverMarketContent(owner: owner).id(owner)
        } else {
            Text("Sign in as a driver to check market data.")
        }
    }
}

private struct DriverMarketContent: View {
    let owner: EusoTripSession.AuthenticatedScope
    @EnvironmentObject private var session: EusoTripSession
    @StateObject private var watches = LaneWatches()
    @State private var refreshing = false
    private func reload() async {
        guard !refreshing, owner == session.authenticatedScope else { return }
        refreshing = true
        defer { refreshing = false }
        async let watchRead: Void = watches.load(session, owner)
        await model.load()
        await watchRead
    }

    @Environment(\.palette) private var palette
    @StateObject private var model = MEMarketModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private func r1(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) }
    private func band(_ r: Double?) -> Color {
        guard let r else { return palette.bgCardSoft }
        switch r {
        case ..<1.5: return Color(hex: 0x8B7CF6).opacity(0.25)
        case ..<2.0: return Color(hex: 0x8B7CF6).opacity(0.45)
        case ..<2.5: return Color(hex: 0x8B7CF6).opacity(0.65)
        case ..<3.0: return Color(hex: 0x8B7CF6).opacity(0.85)
        default: return Brand.magenta
        }
    }
    private func trend(_ z: MEMarketModel.Zone) -> (String, String) {
        guard let now = model.days[z.id]?.last?.ratio, let then = model.weekAgo(z) else { return ("No trend", "minus") }
        if now > then * 1.08 { return ("Rising", "arrow.up.right") }
        if now < then * 0.92 { return ("Easing", "arrow.down.right") }
        return ("Steady", "minus")
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if model.error != nil {
                    LSStatusBox(title: "Demand did not update", detail: "Refresh to check current demand.", color: Brand.warning)
                }
                if model.loading && model.updatedAt == nil { MELoadingLines() }
                else if model.updatedAt != nil { hero }
                MarketWatchesPanel(watches: watches, owner: owner)
                if model.historyFailed { Text("Some states have no demand history. Refresh to try again.") }
                if !model.zones.isEmpty { grid }
                if model.fuelFailed { Text("Fuel prices did not update. Refresh to try again.") }
                if !model.fuel.isEmpty { fuelCard }
                Group {
                    MESubjectCard(title: "MARKET DATA") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Demand shows posted loads per truck in each zone. Fuel prices come from regional reports. Actual rates can differ.")
                                .font(.system(size: 14)).foregroundStyle(palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                            LSPrimaryButton(title: "Open rate sheet") {
                                NotificationCenter.default.post(name: .eusoDriverMeNavSwap, object: nil, userInfo: ["screenId": "104"])
                            }
                        }
                    }
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 14).padding(.top, 56)
        }
        .task { await reload(); withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) { shown = true } }
        .refreshable { await reload() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("DRIVER · EUSOWALLET · MARKET").font(.system(size: 12, weight: .bold)).tracking(1.2).foregroundStyle(LinearGradient.primary)
                Text("Market Intelligence").font(.system(size: 30, weight: .bold)).foregroundStyle(palette.textPrimary)
                if let at = model.updatedAt {
                    Text("DEMAND UPDATED \(at.formatted(date: .omitted, time: .shortened))").font(.system(size: 12, weight: .medium, design: .monospaced)).tracking(1.0).foregroundStyle(palette.textSecondary)
                }
            }
            Spacer()
            LSQuietButton(title: "Refresh") { Task { await reload() } }.disabled(refreshing)
        }
    }

    @ViewBuilder private var hero: some View {
        if let z = model.zones.first, let r = z.liveRatio {
            let t = trend(z)
            VStack(alignment: .leading, spacing: 6) {
                Text("DEMAND IN \((z.name ?? "YOUR AREA").uppercased()) TODAY").font(.system(size: 12, weight: .bold)).tracking(1.2).foregroundStyle(LinearGradient.primary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(r1(r)).font(.system(size: 56, weight: .bold)).foregroundStyle(palette.textPrimary).contentTransition(.numericText())
                    Text("loads per truck").font(.system(size: 20, weight: .semibold)).foregroundStyle(palette.textSecondary)
                }
                HStack(spacing: 6) {
                    Image(systemName: t.1).font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                    if let current = model.days[z.id]?.last?.ratio, let prior = model.weekAgo(z) {
                        Text("State average. \(r1(current)) loads per truck today. \(r1(prior)) a week ago.")
                            .font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                    } else {
                        Text("State comparison unavailable.").font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                    }
                }
                let diesel = model.diesel(for: z.state)
                Text([z.liveRate.map { "The average rate is \(LSFormat.money($0, "USD")) per mile." }, diesel?.priceUsdGal.map { "Diesel in \(diesel?.regionCode ?? "") costs \(LSFormat.money($0, "USD")) per gallon." } ?? "Local diesel price unavailable."].compactMap { $0 }.joined(separator: " "))
                    .font(.system(size: 15)).foregroundStyle(palette.textPrimary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            LSStatusBox(title: "No live demand reading", detail: "No zone data is available. Refresh to try again.", color: palette.textSecondary)
        }
    }

    private var grid: some View {
        let first = model.days.values.first?.first?.id
        let last = model.days.values.first?.last?.id
        return MESubjectCard(title: "HOT ZONES", tag: [first, last].compactMap { $0?.formatted(.dateTime.month(.abbreviated).day()) }.joined(separator: " TO ").uppercased(), tagColor: palette.textSecondary) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Daily loads per truck by state. The number on the right shows current zone demand.").font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                HStack(spacing: 3) {
                    Color.clear.frame(width: 96)
                    ForEach(model.days.values.first ?? [], id: \.id) { d in
                        Text(d.id.formatted(.dateTime.day())).font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Calendar.current.isDateInToday(d.id) ? palette.textPrimary : palette.textSecondary).frame(maxWidth: .infinity)
                    }
                    Color.clear.frame(width: 54)
                }
                ForEach(Array(model.zones.enumerated()), id: \.element.id) { i, z in
                    HStack(spacing: 3) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(z.name ?? z.id).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                            if let state = z.state { Text(state).font(.system(size: 10)).foregroundStyle(palette.textTertiary) }
                        }
                        .frame(width: 96, alignment: .leading)
                        ForEach(model.days[z.id] ?? [], id: \.id) { d in
                            let today = Calendar.current.isDateInToday(d.id)
                            RoundedRectangle(cornerRadius: 4).fill(band(d.ratio))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(today ? palette.textPrimary : Color.clear, lineWidth: 1.5))
                                .frame(maxWidth: .infinity).frame(height: 22)
                                .opacity(shown ? 1 : 0)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(Double(i) * 0.05), value: shown)
                        }
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(z.liveRatio.map(r1) ?? "—").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.textPrimary)
                            Text(trend(z).0).font(.system(size: 10)).foregroundStyle(palette.textSecondary)
                        }
                        .frame(width: 54, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(z.name ?? z.id), \(z.liveRatio.map(r1) ?? "no reading") loads per truck. State trend. \(trend(z).0)")
                }
                HStack(spacing: 10) {
                    ForEach([(1.0, "under 1.5"), (1.7, "1.5 to 2"), (2.2, "2 to 2.5"), (2.7, "2.5 to 3"), (3.2, "3 or more")], id: \.1) { v in
                        HStack(spacing: 3) { RoundedRectangle(cornerRadius: 2).fill(band(v.0)).frame(width: 12, height: 10); Text(v.1) }
                    }
                }
                .font(.system(size: 10)).foregroundStyle(palette.textSecondary)
                let hot = model.zones.filter { ($0.liveRatio ?? 0) >= 3 }
                if !hot.isEmpty {
                    Text("Hot today, at 3 loads or more for each truck: \(hot.map { "\($0.name ?? $0.id) (\(r1($0.liveRatio ?? 0)))" }.joined(separator: " and ")).")
                        .font(.system(size: 14)).foregroundStyle(palette.textPrimary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var fuelCard: some View {
        let rows = model.fuel.sorted { ($0.regionName ?? "") < ($1.regionName ?? "") }.prefix(8)
        return MESubjectCard(title: "FUEL PRICES", tag: "REGIONAL PRICES", tagColor: palette.textSecondary) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(rows), id: \.id) { f in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(product(f.productCode)), \(f.regionName ?? f.regionCode)").font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                            if let d = LSFormat.day(f.periodDate) { Text(d).font(.system(size: 12)).foregroundStyle(palette.textSecondary) }
                        }
                        Spacer()
                        Text(f.priceUsdGal.map { "\(LSFormat.money($0, "USD")) per gallon" } ?? "—").font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    }
                }
            }
        }
    }

    private func product(_ code: String) -> String {
        let c = code.lowercased()
        if c == "epd2d" || c.hasPrefix("d") || c.contains("diesel") || c.contains("ulsd") { return "Diesel" }
        if c.contains("gas") || c.hasPrefix("m") || c.hasPrefix("r") { return "Gasoline" }
        return code.uppercased()
    }
}


private struct MarketPlace: Codable, Hashable {
    let city, state, country: String
    var label: String { "\(city), \(state)" }
    static func us(_ city: String?, _ state: String?, _ country: String?) -> Self? {
        guard let city, let state, ["US", "USA"].contains(country ?? ""),
              "AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY".split(separator: " ").contains(Substring(state)) else { return nil }
        let clean = city.split(separator: " ").joined(separator: " ").replacingOccurrences(of: "’", with: "'")
        guard clean.utf16.count <= 100, clean.rangeOfCharacter(from: .letters) != nil,
              clean.rangeOfCharacter(from: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " .'-")).inverted) == nil else { return nil }
        return Self(city: clean, state: state, country: "US")
    }
}

private struct MarketLane: Codable, Equatable {
    let origin, destination: MarketPlace
    let equipmentType: String
    var equipmentModel: String?
    var title: String { "\(origin.label) to \(destination.label)" }
    var valid: Bool {
        MarketPlace.us(origin.city, origin.state, origin.country) == origin &&
        MarketPlace.us(destination.city, destination.state, destination.country) == destination &&
        origin.label.uppercased() != destination.label.uppercased() &&
        Self.types.contains(equipmentType)
    }
    static let types = "tanker dry_van flatbed reefer step_deck lowboy gas_tank cryogenic hazmat_van bulk_hopper food_grade_tank water_tank conestoga curtainside intermodal double_drop dump_trailer auto_carrier livestock log_trailer grain_hopper hopper pneumatic end_dump intermodal_chassis".split(separator: " ").map(String.init)
    static func label(_ type: String) -> String {
        switch type {
        case "reefer": return "Refrigerated trailer"
        case "hazmat_van": return "Hazardous materials van"
        default: return type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

private struct MarketReceipt: Decodable, Identifiable {
    let watchId: Int
    let requestId: String
    let lane: MarketLane
    let status: String
    let stoppedAt: String?
    let savedAt: String
    var id: Int { watchId }
    var valid: Bool {
        watchId > 0 && UUID(uuidString: requestId) != nil && lane.valid &&
        LSFormatShim.date(savedAt) != nil &&
        ((status == "watching" && stoppedAt == nil) ||
         (status == "stopped" && stoppedAt.flatMap(LSFormatShim.date) != nil))
    }
}

private struct MarketIntent: Codable, Equatable {
    let requestId: String
    let lane: MarketLane
    let watchId: Int?
    var stopping: Bool { watchId != nil }
    func matches(_ row: MarketReceipt) -> Bool {
        row.valid && row.requestId == requestId && row.lane == lane &&
        (watchId == nil || row.watchId == watchId)
    }
}

@MainActor
private final class LaneWatches: ObservableObject {
    typealias Scope = EusoTripSession.AuthenticatedScope
    @Published var rows: [MarketReceipt]?
    @Published var readFailed = false
    @Published var pending: MarketIntent?
    @Published var busy = false
    @Published var retry = false
    @Published var notice: String?
    @Published var presented = false
    @Published var stop: MarketReceipt?
    private var revision = UUID()
    private let vault = MarketKeychain(service: "com.app.eusotrip.market.lane.v1")
    private func key(_ scope: Scope) -> String {
        [scope.userID, scope.companyID ?? "", scope.role].map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
    }
    private func stored(_ scope: Scope) throws -> MarketIntent? {
        guard let value = vault.load(key: key(scope)) else { return nil }
        let intent = try JSONDecoder().decode(MarketIntent.self, from: Data(value.utf8))
        guard intent.lane.valid, UUID(uuidString: intent.requestId) != nil,
              (intent.watchId ?? 1) > 0 else { throw EusoTripAPIError.empty }
        return intent
    }
    func load(_ session: EusoTripSession, _ owner: Scope) async {
        guard !busy else { return }
        await refreshList(session, owner)
    }
    private func refreshList(_ session: EusoTripSession, _ owner: Scope) async {
        guard owner == session.authenticatedScope, owner.role.uppercased() == "DRIVER",
              let company = owner.companyID, !company.isEmpty else { readFailed = true; return }
        let token = UUID()
        revision = token
        do {
            do {
                pending = try stored(owner)
            } catch {
                // Retain damaged data for recovery. Never replay an invalid intent.
                let k = key(owner)
                guard let raw = vault.load(key: k),
                      vault.save(key: k + ".invalid", value: raw) else { throw error }
                vault.delete(key: k)
                guard vault.load(key: k) == nil else { throw error }
                pending = nil
                notice = "The device could not read the last request. Check the lane list before you try again."
            }
            let list: [MarketReceipt] = try await EusoTripAPI.shared.queryNoInput("marketPricing.getLaneWatches")
            guard owner == session.authenticatedScope, token == revision else { return }
            guard list.allSatisfy({ $0.valid && $0.status == "watching" }),
                  Set(list.map(\.watchId)).count == list.count,
                  Set(list.map(\.requestId)).count == list.count else { throw EusoTripAPIError.empty }
            rows = list
            readFailed = false
        } catch {
            if owner == session.authenticatedScope && token == revision { readFailed = true }
        }
    }

    private func rejected(_ error: Error) -> Bool {
        guard let api = error as? EusoTripAPIError else { return false }
        switch api {
        case .forbidden: return true
        case .httpStatus(let code, _): return [400, 403, 409, 422].contains(code)
        default: return false
        }
    }
    enum Action { case submit(MarketIntent), check, repeatRequest }
    func run(_ action: Action, _ session: EusoTripSession, _ owner: Scope) async {
        guard !busy, owner == session.authenticatedScope, owner.role.uppercased() == "DRIVER",
              owner.companyID?.isEmpty == false else { return }
        let intent: MarketIntent
        do {
            let existing = try stored(owner)
            switch action {
            case .submit(let new):
                guard existing == nil, !readFailed, rows != nil, new.lane.valid else {
                    pending = existing
                    presented = false
                    return
                }
                let value = String(decoding: try JSONEncoder().encode(new), as: UTF8.self)
                guard vault.save(key: key(owner), value: value) else { throw EusoTripAPIError.empty }
                intent = new
            case .check, .repeatRequest:
                if case .repeatRequest = action, !retry { return }
                guard let existing, existing == pending else {
                    await load(session, owner)
                    return
                }
                intent = existing
            }
        } catch {
            notice = "The device could not save the request. Try again."
            return
        }
        busy = true
        pending = intent
        revision = UUID()
        notice = nil
        retry = false
        defer { busy = false }
        do {
            let row: MarketReceipt
            switch action {
            case .check:
                row = try await EusoTripAPI.shared.query("marketPricing.getLaneWatchStatus", input: ["requestId": intent.requestId])
            default:
                if let watchId = intent.watchId {
                    row = try await EusoTripAPI.shared.mutation("marketPricing.stopWatchingLane", input: ["watchId": watchId])
                } else {
                    struct Input: Encodable { let requestId: String; let lane: MarketLane }
                    row = try await EusoTripAPI.shared.mutation("marketPricing.watchLane", input: Input(requestId: intent.requestId, lane: intent.lane))
                }
            }
            guard owner == session.authenticatedScope, try stored(owner) == intent else { return }
            guard intent.matches(row) else { throw EusoTripAPIError.empty }
            if intent.stopping && row.status == "watching" {
                retry = true
                notice = "You still watch this lane. Try again."
                presented = false
                return
            }
            vault.delete(key: key(owner))
            pending = nil
            rows?.removeAll { $0.watchId == row.watchId }
            if row.status == "watching" { rows?.insert(row, at: 0) }
            presented = false
            notice = row.status == "watching" ? "You now watch \(row.lane.title)." : "You no longer watch \(row.lane.title)."
        } catch {
            guard owner == session.authenticatedScope, (try? stored(owner)) == intent else { return }
            if error is LaneWatchRecordMissing && intent.stopping {
                vault.delete(key: key(owner))
                pending = nil
                presented = false
                notice = "The watch record is unavailable. Check your lane list."
                await refreshList(session, owner)
                return
            }
            if case .check = action {
                retry = error is LaneWatchRecordMissing
                notice = retry ? "The server found no record. Retry the same request." : "The result is unknown. Check the status again."
                return
            } else if rejected(error) {
                vault.delete(key: key(owner))
                pending = nil
                notice = "The server rejected the change. Check your lanes."
                // Keep the selections in the confirmation sheet after a rejection.
                await refreshList(session, owner)
                if presented {
                    if readFailed {
                        notice = "The change failed. Close this sheet and refresh your lanes."
                    } else if intent.stopping {
                        notice = "The change failed. Check the lane before you try again."
                    } else {
                        notice = "The change failed. Check the cities and equipment."
                    }
                }
                return
            }
            presented = false
            notice = "The result is unknown. Check the status."
            return
        }
        await refreshList(session, owner)
    }
}

private struct MarketCityField: View {
    let label: String
    @Binding var selection: MarketPlace?
    @State private var text = ""
    @State private var choices: [MarketPlace] = []
    @State private var message = ""
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption.monospaced()).foregroundStyle(palette.textSecondary)
            TextField("City, state", text: Binding(get: { text }, set: {
                text = $0
                selection = nil
                choices = []
                message = ""
            })).accessibilityLabel(label).autocorrectionDisabled()
            ForEach(choices, id: \.self) { place in
                Button(place.label) {
                    selection = place
                    text = place.label
                    choices = []
                    message = ""
                }.frame(minHeight: 44)
            }
            if !message.isEmpty { Text(message).font(.caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LinearGradient.primary))
        .task(id: text) {
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count >= 2, selection == nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(400))
                let hits = try await HereGeocodingClient.shared.geocode(query: query, limit: 8)
                guard !Task.isCancelled, selection == nil else { return }
                var seen = Set<MarketPlace>()
                choices = hits.compactMap {
                    MarketPlace.us($0.address.city, $0.address.stateCode, $0.address.countryCode)
                }.filter { seen.insert($0).inserted }
                message = choices.isEmpty ? "Enter a US city and state." : ""
            } catch {
                if !Task.isCancelled { message = "Search failed. Enter the city again." }
            }
        }
    }
}

private struct MarketWatchSheet: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var session: EusoTripSession
    @ObservedObject var watches: LaneWatches
    let owner: LaneWatches.Scope
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var origin: MarketPlace?
    @State private var destination: MarketPlace?
    @State private var equipment = ""
    private var lane: MarketLane? {
        guard let origin, let destination else { return nil }
        return MarketLane(origin: origin, destination: destination, equipmentType: equipment)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(watches.stop == nil ? "WATCH A LANE" : "STOP WATCHING")
                        .font(.caption.monospaced().bold()).foregroundStyle(LinearGradient.primary)
                    Spacer()
                    Button { watches.presented = false } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.accessibilityLabel("Close")
                }
                if let record = watches.stop {
                    Text("Stop watching \(record.lane.title)?").font(.title2.bold())
                    Text("This removes the lane from your list. Your loads stay the same.")
                } else {
                    Text(lane?.title ?? "Select a lane").font(.title2.bold())
                    Text("Select two US cities and the equipment. This action does not post a load or submit a bid.")
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(alignment: .top))
                    layout {
                        MarketCityField(label: "FROM", selection: $origin)
                        MarketCityField(label: "TO", selection: $destination)
                    }
                    Menu {
                        ForEach(MarketLane.types, id: \.self) { type in
                            Button(MarketLane.label(type)) { equipment = type }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("EQUIPMENT").font(.caption.monospaced())
                                Text(equipment.isEmpty ? "Select equipment" : MarketLane.label(equipment)).bold()
                            }
                            Spacer()
                            Image(systemName: "chevron.down")
                        }.padding(12).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LinearGradient.primary))
                    }
                    if let lane, lane.origin.label.uppercased() == lane.destination.label.uppercased() {
                        Text("Select a different destination.")
                    } else if lane?.valid == true { Text("Weekly rates are unavailable.") }
                }
                if let notice = watches.notice { Text(notice) }
                LSPrimaryButton(title: watches.stop == nil ? "Watch this lane" : "Stop watching",
                                enabled: !watches.readFailed && (watches.stop != nil || lane?.valid == true), busy: watches.busy) {
                    guard let selected = watches.stop?.lane ?? lane else { return }
                    let command = MarketIntent(requestId: watches.stop?.requestId ?? UUID().uuidString.lowercased(),
                                               lane: selected, watchId: watches.stop?.id)
                    Task { await watches.run(.submit(command), session, owner) }
                }
                LSQuietButton(title: watches.stop == nil ? "Cancel" : "Keep watching") { watches.presented = false }
            }.padding(20).disabled(watches.busy)
        }.interactiveDismissDisabled(watches.busy)
         .presentationDetents([.fraction(watches.stop == nil ? 0.66 : 0.48), .large])
         .presentationDragIndicator(.visible)
    }
}

private struct MarketWatchesPanel: View {
    @EnvironmentObject private var session: EusoTripSession
    @Environment(\.palette) private var palette
    @ObservedObject var watches: LaneWatches
    let owner: LaneWatches.Scope
    private func open(_ row: MarketReceipt?) {
        watches.stop = row
        watches.notice = nil
        watches.presented = true
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notice = watches.notice { Text(notice).font(.subheadline) }
            if let request = watches.pending {
                Text(request.stopping ? "Stop watching \(request.lane.title)" : "Watch \(request.lane.title)")
                LSPrimaryButton(title: "Check status", busy: watches.busy) {
                    Task { await watches.run(.check, session, owner) }
                }
                if watches.retry {
                    LSQuietButton(title: "Try again") { Task { await watches.run(.repeatRequest, session, owner) } }
                        .disabled(watches.busy)
                }
            }
            if watches.readFailed {
                LSStatusBox(title: "Lane list unavailable", detail: "Refresh the list to check your lanes.", color: Brand.warning,
                            actions: [("Refresh", { Task { await watches.load(session, owner) } })])
            }
            if let rows = watches.rows {
                LSPrimaryButton(title: "Watch a lane", enabled: watches.pending == nil && !watches.readFailed && !watches.busy) { open(nil) }
                MESubjectCard(title: "LANES YOU WATCH", tag: String(rows.count), tagColor: palette.textSecondary) {
                    VStack(alignment: .leading, spacing: 10) {
                        if rows.isEmpty && !watches.readFailed && watches.pending == nil { Text("You do not watch any lanes.") }
                        ForEach(rows) { row in
                            Text(row.lane.title).bold()
                            Text([MarketLane.label(row.lane.equipmentType), row.lane.equipmentModel].compactMap { $0 }.joined(separator: " · "))
                            Text("Weekly rates are unavailable.").font(.caption).foregroundStyle(palette.textSecondary)
                            Button("Stop watching") { open(row) }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                                .disabled(watches.pending != nil || watches.readFailed || watches.busy)
                                .accessibilityLabel("Stop watching \(row.lane.title)")
                            Divider()
                        }
                    }
                }
            } else if !watches.readFailed { MELoadingLines() }
        }
        .sheet(isPresented: $watches.presented) {
            MarketWatchSheet(watches: watches, owner: owner).environment(\.palette, palette)
        }
    }
}

// File-local ports from MeKit, LoadSuite, Glass and the session keychain.
private struct HomePanelMaterial: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let blue = Color(hex: dark ? 0x4F7DFF : 0x6E9BFF)
        let pink = Color(hex: dark ? 0xE257F0 : 0xE48CF2)
        let colors = [blue, Color(hex: dark ? 0x9B5CFF : 0xA98BFF), pink]
        let crown = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
        let outline = RoundedRectangle(cornerRadius: cornerRadius)
        content
            .background {
                if dark {
                    ZStack {
                        LinearGradient(colors: [Color(hex: 0x141729), Color(hex: 0x1E1830)],
                                       startPoint: .topLeading, endPoint: UnitPoint(x: 1, y: 0.2))
                        EllipticalGradient(colors: [blue.opacity(0.16), .clear], center: UnitPoint(x: 0.05, y: 0.1), endRadiusFraction: 0.7)
                        EllipticalGradient(colors: [pink.opacity(0.14), .clear], center: UnitPoint(x: 0.95, y: 0.9), endRadiusFraction: 0.7)
                    }.clipShape(outline)
                } else {
                    outline.fill(Color.white)
                }
            }
            .overlay(outline.strokeBorder(LinearGradient(colors: colors, startPoint: .topLeading,
                            endPoint: UnitPoint(x: 1, y: 0.35)).opacity(0.9), lineWidth: 1.25))
            .overlay(outline.strokeBorder(crown, lineWidth: 2.6).mask {
                VStack(spacing: 0) {
                    Rectangle().frame(height: 36)
                    Spacer(minLength: 0)
                    Rectangle().frame(height: 36)
                }
            })
            .overlay(alignment: .top) {
                Rectangle().fill(.white.opacity(dark ? 0.08 : 0.7)).frame(height: 1)
                    .padding(.horizontal, 22).padding(.top, 2.6)
            }
            .background(alignment: .bottom) {
                if dark {
                    Capsule().fill(Color(hex: 0x6D3BFF).opacity(0.26))
                        .frame(height: 36).padding(.horizontal, 18).offset(y: 12).blur(radius: 16)
                }
            }
    }
}

private struct StatusBoxMaterial: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let color: Color
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(outline.fill(scheme == .dark ? Color(hex: 0x141729) : Color.white))
            .overlay(outline.strokeBorder(color.opacity(0.85), lineWidth: 1.1))
            .overlay(outline.strokeBorder(color, lineWidth: 2.6).mask {
                VStack(spacing: 0) {
                    Rectangle().frame(height: 30)
                    Spacer(minLength: 0)
                    Rectangle().frame(height: 30)
                }
            })
    }
}

private struct LSPrimaryButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var enabled: Bool = true
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(palette.textPrimary) }
                Text(title).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(enabled ? palette.textPrimary : palette.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.bgCard))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(enabled ? AnyShapeStyle(LinearGradient.primary) : AnyShapeStyle(palette.borderFaint),
                              lineWidth: enabled ? 1.6 : 1.2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
        .accessibilityLabel(title)
    }
}

private struct LSQuietButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var destructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(destructive ? Brand.danger : palette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.bgCardSoft))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.borderSoft, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct LSStatusBox: View {
    @Environment(\.palette) private var palette
    let title: String
    let detail: String
    var color: Color = Brand.warning
    var actions: [(String, () -> Void)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 16)).foregroundStyle(color)
                Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(detail).font(.system(size: 15)).foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !actions.isEmpty {
                HStack(spacing: 10) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, a in
                        LSQuietButton(title: a.0, action: a.1)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StatusBoxMaterial(color: color))
    }
}

private struct MESubjectCard<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var tag: String? = nil
    var tagColor: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased()).font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(palette.textSecondary).lineLimit(1)
                Spacer(minLength: 8)
                if let tag {
                    Text(tag.uppercased()).font(.system(size: 13, weight: .bold, design: .monospaced)).tracking(1.0)
                        .foregroundStyle(tagColor ?? Brand.success).lineLimit(1)
                }
            }
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HomePanelMaterial(cornerRadius: 26))
    }
}

private struct MELoadingLines: View {
    @Environment(\.palette) private var palette
    var count = 3
    @State private var pulse = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 6).fill(palette.bgCardSoft)
                    .frame(width: [240, 180, 210, 160][i % 4], height: 16)
            }
        }
        .opacity(pulse ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
        .accessibilityLabel("Loading")
    }
}

private enum LSFormat {
    static func money(_ value: Double, _ code: String?) -> String {
        guard let code = code?.uppercased(), code.count == 3 else {
            return value.formatted(.number.precision(.fractionLength(0...2)))
        }
        return value.formatted(.currency(code: code).precision(.fractionLength(0...2)))
    }

    static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: iso) { return d }
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
        return day.date(from: String(iso.prefix(10)))
    }

    static func dayTime(_ iso: String?) -> String? {
        date(iso).map { $0.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
    }

    static func day(_ iso: String?) -> String? {
        date(iso).map { $0.formatted(.dateTime.month(.abbreviated).day()) }
    }

    static func time(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }
}

private struct MarketKeychain {
    let service: String

    /// Atomic update-or-insert. The old delete-then-add sequence created a
    /// crash window where a valid session disappeared between Security calls,
    /// and it ignored every OSStatus. Returning success lets focused callers
    /// and diagnostics verify persistence without exposing secret bytes.
    @discardableResult
    func save(key: String, value: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let changes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func load(key: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(key: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(q as CFDictionary)
    }
}
