//
//  064_TheHaulLeaderboard.swift
//  EusoTrip — The Haul · Leaderboard (W1HL04 "The Leaderboard and the
//  choice to show"; open flat: the board on the lead leaf, you and how
//  places work on the trail; the choice is a sheet over both leaves).
//
//  The company's drivers who chose to show, placed by the missions The Haul
//  counted this week; a tie shares a place. The driver is on it only by
//  choice, under the name form they pick, and can stop at any time.
//  Wires: gamification.getLeaderboard (period week, opt-in only),
//  setLeaderboardVisibility (account and company checks).
//

import SwiftUI

private struct HaulBoard: Decodable {
    struct Leader: Decodable, Identifiable { let place: Int?; let rank: Int; let userId: Int; let name: String; let missionsCounted: Int; var id: Int { userId } }
    struct Me: Decodable { let place: Int?; let missionsCounted: Int; let showing: Bool }
    let viewerId: Int
    let companyId: Int
    let nameForm: String
    let companyName: String?
    let leaders: [Leader]
    let me: Me
}

private struct HaulVisibility: Decodable {
    let requestKey: String?
    let showing: Bool
    let nameForm: String
    let companyName: String?
}

struct TheHaulLeaderboard: View {
    @EnvironmentObject private var session: EusoTripSession
    var embedded = false
    var body: some View {
        WeeklyCompanyBoard(embedded: embedded)
            .id([session.user?.id, session.user?.companyId, session.user?.role])
    }
}

private struct WeeklyCompanyBoard: View {
    let embedded: Bool
    @State private var generation = UUID()

    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @EnvironmentObject private var session: EusoTripSession
    @ObservedObject private var reach = OfflineReachabilityHub.shared

    @State private var board: HaulBoard?
    @State private var visibility: HaulVisibility?
    @State private var updatedAt: Date?
    @State private var failedAt: Date?
    @State private var offlineSince: Date?
    @State private var choosing = false
    @State private var nameForm = "first_last_initial"
    @State private var sending = false
    @State private var changeNote: (String, Bool)?

    private var twoLeaves: Bool { !embedded && sizeClass == .regular }
    private var company: String { board?.companyName ?? visibility?.companyName ?? "your company" }
    private var showing: Bool { visibility?.showing ?? board?.me.showing ?? false }
    private var myId: Int? { session.user.flatMap { Int($0.id) } }

    private func nameChoice(_ form: String) -> String {
        let parts = (session.user?.name ?? "").split(separator: " ").map(String.init)
        guard let first = parts.first else { return form == "initials" ? "Initials" : "First name, last initial" }
        let lastInitial = parts.count > 1 ? "\(parts.last!.prefix(1))." : ""
        return form == "initials" ? "\(first.prefix(1)). \(lastInitial)".trimmingCharacters(in: .whitespaces) : "\(first) \(lastInitial)".trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        Group {
            if twoLeaves {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView(showsIndicators: false) { lead.padding(.horizontal, Space.s4) }.frame(maxWidth: .infinity)
                    Color.clear.frame(width: 44)
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: Space.s3) {
                            Text("YOU AND THE LEADERBOARD").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary)
                            youCard
                            placesCard
                            footnote
                        }
                        .padding(.horizontal, Space.s4).padding(.top, Space.s4)
                    }.frame(maxWidth: .infinity)
                }

            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: Space.s4) {
                        lead
                        youCard
                        placesCard
                        footnote
                        Color.clear.frame(height: 96)
                    }
                    .padding(.horizontal, Space.s4)
                }
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: reach.isOnline) { _, online in
            if online { offlineSince = nil; Task { await refresh() } } else { offlineSince = Date() }
        }
        .sheet(isPresented: $choosing) { choiceSheet.presentationDetents([.large]) }
    }

    @MainActor
    private func refresh() async {
        guard reach.isOnline else { if offlineSince == nil { offlineSince = Date() }; return }
        let token = UUID()
        generation = token
        guard let owner = myId, owner > 0 else { failedAt = Date(); return }
        struct In: Encodable { let expectedUserId: Int; let period: String; let category: String; let limit: Int; let roleFilter: String }
        do {
            let bb: HaulBoard = try await EusoTripAPI.shared.query("gamification.getLeaderboard", input: In(expectedUserId: owner, period: "week", category: "points", limit: 50, roleFilter: "own"))
            guard token == generation, owner == myId else { return }
            guard bb.viewerId == owner, bb.companyId > 0, ["first_last_initial", "initials"].contains(bb.nameForm) else {
                throw URLError(.cannotParseResponse)
            }
            board = bb
            visibility = HaulVisibility(requestKey: nil, showing: bb.me.showing, nameForm: bb.nameForm, companyName: bb.companyName)
            nameForm = bb.nameForm
            updatedAt = Date(); failedAt = nil
        } catch {
            guard token == generation, owner == myId else { return }
            board = nil; visibility = nil; failedAt = Date()
        }
    }

    @MainActor
    private func setShowing(_ on: Bool) async {
        guard reach.isOnline else { changeNote = ("Connect to change your visibility.", true); return }
        guard !sending, let owner = myId, let current = board, current.viewerId == owner else { return }
        generation = UUID()
        sending = true
        defer { sending = false }
        struct In: Encodable { let expectedUserId: Int; let expectedCompanyId: Int; let showing: Bool; let nameForm: String; let requestKey: String }
        let key = UUID().uuidString.lowercased()
        do {
            let r: HaulVisibility = try await EusoTripAPI.shared.mutation("gamification.setLeaderboardVisibility", input: In(expectedUserId: owner, expectedCompanyId: current.companyId, showing: on, nameForm: nameForm, requestKey: key))
            guard owner == myId, r.requestKey == key, r.showing == on, r.nameForm == nameForm else {
                throw URLError(.cannotParseResponse)
            }
            visibility = r
            changeNote = nil
            choosing = false
            await refresh()
        } catch {
            guard owner == myId else { return }
            await refresh()
            changeNote = ("Check your visibility before you try again.", true)
            choosing = false
        }
    }

    private var lead: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            if !embedded { HaulPageHead(title: "Leaderboard", subtitle: "Driver · truck · \(company) · this week", updatedAt: updatedAt, failedAt: failedAt) }
            if let since = offlineSince {
                HStack(alignment: .top, spacing: 6) {
                    EusoSymbol("exclamationmark.triangle", size: 13)
                    Text("Offline since \(since.formatted(date: .omitted, time: .shortened)). Leaderboard last updated\(updatedAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? " before you went offline").")
                }
                .font(.system(size: 15)).foregroundStyle(Brand.warning)
            }
            if let board {
                boardCard(board)
            } else if failedAt != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The leaderboard is unavailable.").font(.system(size: 19, weight: .bold)).foregroundStyle(palette.textPrimary)
                    Button { Task { await refresh() } } label: {
                        Text("TRY AGAIN").font(EType.mono(.body)).tracking(1.2).foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 48).modifier(EusoOutlinedCTA(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
                .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Space.s5)
            }
        }
        .padding(.top, Space.s3)
    }

    private func boardCard(_ b: HaulBoard) -> some View {
        let top = max(1, b.leaders.map(\.missionsCounted).max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            HaulCardLabel(label: "THIS WEEK AT \(company.uppercased())", icon: "chart.bar", trailing: "\(b.leaders.count) SHOWN")
            Text("Drivers who opted in, ranked by missions completed this week")
                .font(EType.mono(.caption)).foregroundStyle(palette.textSecondary).padding(.vertical, 8)
            if b.leaders.isEmpty {
                Text("No drivers at \(company) are on the leaderboard this week.").font(.system(size: 15)).foregroundStyle(palette.textSecondary).padding(.vertical, 8)
            }
            ForEach(b.leaders) { l in
                let me = l.userId == myId
                let n = l.missionsCounted
                HStack(alignment: .center, spacing: 14) {
                    Text("\(l.place ?? l.rank)").font(.system(size: 20, weight: .bold)).foregroundStyle(me ? Brand.blue : palette.textPrimary).frame(width: 24, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.name).font(.system(size: 17, weight: .medium)).foregroundStyle(palette.textPrimary)
                        HStack(spacing: 8) {
                            Text("\(n) \(n == 1 ? "MISSION" : "MISSIONS")").font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                            if me { Text("YOU").font(EType.mono(.micro)).foregroundStyle(Brand.blue) }
                        }
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(0..<5, id: \.self) { i in
                            Capsule().fill(Double(i) < Double(n) / Double(top) * 5 ? AnyShapeStyle(LinearGradient.diagonal) : AnyShapeStyle(palette.textSecondary.opacity(0.18)))
                                .frame(width: 12, height: 6)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(palette.textSecondary.opacity(0.12)).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard(intensity: .feature)
    }

    private var youCard: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HaulCardLabel(label: "YOU", icon: "person")
            if visibility == nil {
                Text("Visibility is unavailable.").foregroundStyle(palette.textSecondary)
            } else if showing {
                Text("Other drivers at \(company) see you as \(nameChoice(nameForm)) with your rank and missions.")
                    .font(.system(size: 16)).foregroundStyle(palette.textPrimary)
            } else {
                Text("Your name is hidden. Your completed missions still count.")
                    .font(.system(size: 16)).foregroundStyle(palette.textPrimary)
            }
            Button {
                if showing { Task { await setShowing(false) } } else { choosing = true }
            } label: {
                Text(showing ? "STOP SHOWING ME" : "SHOW ME ON THE LEADERBOARD").font(EType.mono(.body)).tracking(1.2).foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(sending || visibility == nil || !reach.isOnline)
            .opacity(reach.isOnline ? 1 : 0.5)
            if !reach.isOnline {
                HStack(spacing: 6) {
                    EusoSymbol("exclamationmark.triangle", size: 12)
                    Text("Connect to change your visibility.")
                }
                .font(.system(size: 14)).foregroundStyle(Brand.warning)
            } else if let note = changeNote {
                Text(note.0).font(.system(size: 14)).foregroundStyle(note.1 ? Brand.danger : Brand.success)
            }
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
    }

    private var placesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaulCardLabel(label: "HOW PLACES WORK", icon: "info.circle").padding(.bottom, 8)
            ForEach(Array([
                "Completed missions determine rank. Drivers with the same count share a place.",
                "The leaderboard does not reward speed, skipped rest or extra miles.",
                "The week starts on Monday at 00:00 UTC.",
            ].enumerated()), id: \.offset) { i, line in
                Text(line).font(.system(size: 16)).foregroundStyle(palette.textPrimary)
                    .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(palette.textSecondary.opacity(0.15)).frame(height: 1) } }
            }
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
    }

    private var footnote: some View {
        Text("Updated \(updatedAt?.formatted(date: .omitted, time: .shortened) ?? "") · a mission counts only when The Haul confirms it · only drivers who chose to show are listed")
            .font(EType.mono(.caption)).foregroundStyle(palette.textSecondary)
    }

    private var choiceSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LEADERBOARD · YOUR CHOICE").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary)
                        Text("Showing on the leaderboard").font(.system(size: 24, weight: .bold)).foregroundStyle(palette.textPrimary)
                    }
                    Spacer()
                    Button { choosing = false } label: {
                        EusoSymbol("xmark", size: 13).foregroundStyle(palette.textPrimary).frame(width: 44, height: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
                    }.buttonStyle(.plain).accessibilityLabel("Close")
                }
                info("WHO SEES IT", "person.2", "Drivers at \(company) who opted in.")
                info("WHAT SHOWS", "eye", "Your name as you choose it below, your place and the missions The Haul counted for you this week.")
                info("WHAT STAYS PRIVATE", "lock", "Your location, your loads, your hours and your standing XP.")
                VStack(alignment: .leading, spacing: 10) {
                    HaulCardLabel(label: "YOUR NAME ON IT", icon: "person")
                    ForEach(["first_last_initial", "initials"], id: \.self) { f in
                        Button { nameForm = f } label: {
                            HStack {
                                Text(nameChoice(f)).font(.system(size: 16, weight: .medium)).foregroundStyle(palette.textPrimary)
                                Spacer()
                                if nameForm == f { EusoSymbol("checkmark", size: 12).foregroundStyle(Brand.blue) }
                            }
                            .padding(.horizontal, 14).frame(minHeight: 48)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(nameForm == f ? Brand.blue : palette.textSecondary.opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(nameForm == f ? .isSelected : [])
                    }
                }
                .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
                Text("You can hide yourself at any time. Your missions and rank are not affected.")
                    .font(.system(size: 15)).foregroundStyle(palette.textSecondary)
                Button { Task { await setShowing(true) } } label: {
                    Text(sending ? "SAVING" : "SHOW ME").font(EType.mono(.body)).tracking(1.2).foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48).modifier(EusoOutlinedCTA(cornerRadius: 14))
                }
                .buttonStyle(.plain).disabled(sending)
                Button { choosing = false } label: {
                    Text("NOT NOW").font(EType.mono(.body)).tracking(1.2).foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
                }.buttonStyle(.plain)
            }
            .padding(Space.s5)
        }
        .background(palette.bgSheet.ignoresSafeArea())
    }

    private func info(_ label: String, _ icon: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HaulCardLabel(label: label, icon: icon)
            Text(body).font(.system(size: 16)).foregroundStyle(palette.textPrimary)
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
    }
}

struct TheHaulLeaderboardScreen: View {
    let theme: Theme.Palette

    var body: some View {
        Shell(theme: theme) {
            TheHaulLeaderboard()
        } nav: {
            BottomNav(
                leading: driverNavLeading_064(),
                trailing: driverNavTrailing_064(),
                orbState: .idle
            )
        }
    }
}

private func driverNavLeading_064() -> [NavSlot] {
    [NavSlot(label: "Home",  systemImage: "house",          isCurrent: false),
     NavSlot(label: "Haul",  systemImage: "trophy",         isCurrent: true)]
}
private func driverNavTrailing_064() -> [NavSlot] {
    [NavSlot(label: "My Loads", systemImage: "shippingbox.fill",   isCurrent: false),
     NavSlot(label: "Me",     systemImage: "person",        isCurrent: false)]
}

// MARK: - Previews

#Preview("064 · The Haul Leaderboard · Night · Empty / Live store") {
    TheHaulLeaderboardScreen(theme: Theme.dark)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

#Preview("064 · The Haul Leaderboard · Afternoon · Empty / Live store") {
    TheHaulLeaderboardScreen(theme: Theme.light)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}

private struct HaulPageHead: View {
    @Environment(\.palette) private var palette
    let title: String
    var subtitle: String = "Driver · truck"
    var updatedAt: Date? = nil
    var failedAt: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack {
                Button { NotificationCenter.default.post(name: .eusoDriverMeNavBack, object: nil) } label: { EusoBackButtonFace() }
                    .buttonStyle(.plain).accessibilityLabel("Back to The Haul & Intel")
                Spacer()
                Button {
                    NotificationCenter.default.post(name: .eusoDriverMeNavSwap, object: nil, userInfo: ["screenId": "098"])
                } label: {
                    HStack(spacing: 6) {
                        EusoSymbol("light.beacon.max", size: 12)
                        Text("EMERGENCY").font(EType.mono(.micro)).tracking(1.0)
                    }
                    .foregroundStyle(Brand.danger)
                    .padding(.horizontal, 14).frame(minHeight: 40)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Brand.danger.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 30, weight: .heavy)).foregroundStyle(palette.textPrimary)
                Text([subtitle,
                      failedAt.map { "didn't load at \($0.formatted(date: .omitted, time: .shortened))" },
                      failedAt == nil ? updatedAt.map { "updated \($0.formatted(date: .omitted, time: .shortened))" } : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(EType.mono(.caption)).foregroundStyle(palette.textSecondary)
            }
        }
    }
}

private struct HaulCardLabel: View {
    @Environment(\.palette) private var palette
    let label: String
    let icon: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            EusoSymbol(icon, size: 12).foregroundStyle(Brand.blue)
            Text(label).font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
            Spacer()
            if let trailing { Text(trailing).font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary) }
        }
    }
}

private struct EusoBackButtonFace: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        EusoBackChevron()
            .stroke(Color.primary, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 8, height: 15)
            .offset(x: -1)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(scheme == .dark ? Color(hex: 0x141729) : Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LinearGradient.primary, lineWidth: 1.4))
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.08), radius: 6, y: 2)
            .contentShape(Rectangle())
    }
}

private struct EusoBackChevron: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}


private enum EusoControlFace {
    static let dark = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x182040), location: 0),
            .init(color: Color(hex: 0x131628), location: 0.45),
            .init(color: Color(hex: 0x131628), location: 0.7),
            .init(color: Color(hex: 0x2A1838), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

private struct EusoOutlinedCTA: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(scheme == .dark ? AnyShapeStyle(EusoControlFace.dark) : AnyShapeStyle(Color.white)))
            .overlay(shape.strokeBorder(LinearGradient.primary, lineWidth: 1.5))
            .clipShape(shape)
    }
}

private func EusoSymbol(_ name: String, size: CGFloat) -> some View {
    Image(systemName: name).font(.system(size: size))
}
