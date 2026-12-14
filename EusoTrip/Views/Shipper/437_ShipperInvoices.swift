//
//  437_ShipperInvoices.swift
//  EusoTrip — Shipper · Invoice / AR Management (GLOVE FIT B-2).
//
//  Three surfaces, one file (the Contracts 217 pattern):
//    1. Invoice LIST   — status-filterable ledger, one row per invoice
//                        (number · customer · total · balance due · status
//                        chip · due date). Backed by `invoices.listInvoices`.
//    2. Invoice DETAIL — header card, line items, totals, balance-due,
//                        terms, dunning strip; CTAs send (`invoices.send-
//                        Invoice`) + record payment (`invoices.recordPayment`).
//                        Pushed in-stack via `\.rolePushDetail`.
//    3. CREATE flow    — load/settlement picker, line items, terms selector,
//                        notes, "send now" toggle. Backed by
//                        `invoices.createInvoice`. Pushed in-stack.
//
//  Doctrine:
//    • Zero fabrication — every field surfaces from the live ledger; a
//      blank money column renders an em-dash via `usd2`, never a $0.
//    • No-lingering-load — the shared EusoTripAPI session bounds every
//      call at 22s; every `loading` flag resolves in a `defer`.
//    • Push navigation only — detail + create slide in via the shared
//      `RoleDetailPush` layer (BespokeBackBar), no slide-up modals.
//    • Money terms (net15/30/…) are account-level AR concepts, not
//      mode-dependent freight terms, so they bypass TransportLexicon.
//
//  Powered by ESANG AI™.
//

import SwiftUI
import Network
import CryptoKit

// MARK: - 2-decimal money formatter (AR needs cents)
//
// The shared `usd()` in LifecycleScaffold drops the fraction (good for
// load rates); an AR ledger must show cents. nil/≤0-tolerant: a missing
// balance renders an em-dash, never a fabricated $0.00.

private func usd2(_ amount: Double?, allowZero: Bool = false) -> String {
    guard let v = amount, allowZero || v != 0 else { return "—" }
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return f.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
}

/// Human due-date with a relative overdue/today/in-N-days tail.
private func dueDisplay(_ iso: String?) -> String {
    guard let iso, !iso.isEmpty else { return "—" }
    return humanISO(iso, format: "MMM d, yyyy")
}

// MARK: - Status → pill kind + label

private func invoiceStatusKind(_ status: String) -> StatusPill.Kind {
    switch status.lowercased() {
    case "paid":    return .success
    case "partial": return .info
    case "sent":    return .info
    case "overdue": return .danger
    case "void":    return .neutral
    case "draft":   return .neutral
    default:        return .neutral
    }
}

private func termsLabel(_ terms: String?) -> String {
    switch (terms ?? "").lowercased() {
    case "due_on_receipt": return "Due on receipt"
    case "net15": return "Net 15"
    case "net30": return "Net 30"
    case "net45": return "Net 45"
    case "net60": return "Net 60"
    case "net90": return "Net 90"
    default: return dashIfEmpty(terms)
    }
}

// ============================================================================
// MARK: - 1) Invoice LIST
// ============================================================================

struct ShipperInvoicesScreen: View {
    @EnvironmentObject private var session: EusoTripSession
    let theme: Theme.Palette
    var body: some View {
        Shell(theme: theme) {
            if let scope = session.authenticatedScope {
                ShipperInvoicesBody(scope: scope).id(scope)
            } else {
                Text("Sign in to view invoices.")
            }
        } nav: { shipperLifecycleNav() }
    }
}

// MARK: - Invoices & AR list (W1WB72 on the phone)
//
// The spine; Invoices & AR with Refresh; the figure (invoices in the list)
// and its sentence: each amount shows its currency, and amounts aren't added
// across invoices or currencies, so the list has no total. The status tabs
// with counts; the ledger, each invoice in three lines: number and load with
// the status beside its mark; bill to with the amount and its currency; the
// dates as the list returns them ("not recorded" when absent). Each row opens
// its invoice (issue / payment / void live there). New invoice is quiet.

private struct ShipperInvoicesBody: View {
    @Environment(\.palette) private var palette
    @Environment(\.rolePushDetail) private var pushDetail
    @StateObject private var network = NetworkReachabilityProbe()

    @State private var rows: [InvoicesAPI.InvoiceRow] = []
    @State private var tab: String? = nil
    @State private var loading = true
    @State private var loadError: String? = nil
    @State private var loadedAt: Date? = nil
    @State private var registerRequest = UUID()
    @State private var hasLoadedOnce = false

    private let tabs: [(String?, String)] = [
        (nil, "All"), ("draft", "Draft"), ("sent", "Sent"), ("partial", "Partial"),
        ("overdue", "Overdue"), ("paid", "Paid"), ("void", "Void"),
    ]

    private func key(_ r: InvoicesAPI.InvoiceRow) -> String {
        let s = r.status.lowercased()
        return s == "voided" ? "void" : (s == "partially_paid" ? "partial" : s)
    }
    private var shown: [InvoicesAPI.InvoiceRow] { tab.map { t in rows.filter { key($0) == t } } ?? rows }

    @Environment(\.horizontalSizeClass) private var invoicesSizeClass
    /// W1FB08j: on the inner display the invoice opens beside the list.
    @StateObject private var issueLog: InvoiceIssueLog
    init(scope: EusoTripSession.AuthenticatedScope) {
        _issueLog = StateObject(wrappedValue: InvoiceIssueLog(scope: scope))
    }
    @State private var openedInvoiceId: Int? = nil
    private var invoiceLeaves: Bool { invoicesSizeClass == .regular }
    private var leafInvoiceId: Int? {
        if let openedInvoiceId, shown.contains(where: { $0.id == openedInvoiceId }) { return openedInvoiceId }
        return shown.first?.id
    }

    var body: some View {
        GeometryReader { area in
            if invoiceLeaves && area.size.width >= 760 {
                HStack(alignment: .top, spacing: 0) {
                    listColumn(true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Color.clear.frame(width: 44)
                    Group {
                        if let id = leafInvoiceId {
                            ShipperInvoiceDetailBody(invoiceId: id, issueLog: issueLog, permitted: rows.first(where: { $0.id == id })?.canIssue == true, onChanged: { Task { await reloadInPlace() } }).id(id)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Open an invoice").font(.system(size: 22, weight: .heavy)).foregroundStyle(palette.textPrimary)
                                Text("Select an invoice to view it.").font(.system(size: 15)).foregroundStyle(palette.textSecondary)
                            }
                            .padding(.top, 60).padding(.horizontal, 20)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

            } else {
                listColumn(false)
            }
        }
    }

    private func listColumn(_ useLeaves: Bool) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                spine
                head.padding(.top, 18)
                content(useLeaves).padding(.top, 18)
                Color.clear.frame(height: 110)
            }
            .padding(.horizontal, 20).padding(.top, 56)
        }
        .task { if !hasLoadedOnce { await load() } }
        .refreshable { await load() }
    }

    private var spine: some View {
        HStack(spacing: 8) {
            Circle().fill(network.isOnline ? Brand.success : Brand.warning).frame(width: 7, height: 7)
            Text(network.isOnline
                 ? (loadedAt.map { "Updated \($0.formatted(date: .omitted, time: .shortened)) · invoices you issue" } ?? "Invoices you issue")
                 : "Offline · Last update\(loadedAt.map { " at " + $0.formatted(date: .omitted, time: .shortened) } ?? "")")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.borderFaint).frame(height: 1) }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Invoices & AR").font(.system(size: 34, weight: .bold)).tracking(-0.5).foregroundStyle(palette.textPrimary)
                Spacer()
                Button(network.isOnline ? "Refresh" : "Offline") { Task { await load() } }
                    .font(.system(size: 15, weight: .semibold)).underline(network.isOnline)
                    .foregroundStyle(network.isOnline ? Brand.blue : palette.textTertiary)
                    .disabled(!network.isOnline || loading)
                    .frame(minHeight: 44)
            }
            if hasLoadedOnce && loadError == nil {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(rows.count)").font(.system(size: 44, weight: .bold)).monospacedDigit().foregroundStyle(palette.textPrimary)
                    Text("invoice\(rows.count == 1 ? "" : "s") in the list").font(.system(size: 16)).foregroundStyle(palette.textSecondary)
                }
                Text("Amounts are shown in their own currency. No combined total is shown.")
                    .font(.system(size: 15)).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { openCreate() } label: {
                Text("New invoice").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .modifier(EusoOutlinedCTA(cornerRadius: 12))
            }
            .buttonStyle(.plain).disabled(!network.isOnline)
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func content(_ useLeaves: Bool) -> some View {
        if loading && !hasLoadedOnce {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4).fill(palette.textTertiary.opacity(0.10)).frame(width: 180, height: 13)
                        RoundedRectangle(cornerRadius: 4).fill(palette.textTertiary.opacity(0.10)).frame(height: 10)
                    }
                }
            }
            .padding(18).modifier(HomePanelMaterial(cornerRadius: 22))
            .accessibilityLabel("Loading invoices")
        } else if loadError != nil, rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    WeatherIcons.utility(.alert, size: 18, tint: Brand.danger)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Could not load invoices").font(.system(size: 17, weight: .bold)).foregroundStyle(Brand.danger)
                        Text("Refresh the register to check the amounts.")
                            .font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).modifier(StatusBoxMaterial(color: Brand.danger))
                Button { Task { await load() } } label: {
                    Text("Try again").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary)
                        .padding(.horizontal, 14).frame(minHeight: 44).modifier(EusoOutlinedCTA(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(tabs, id: \.1) { t in
                            let n = t.0.map { k in rows.filter { key($0) == k }.count } ?? rows.count
                            Button { withAnimation(.easeOut(duration: 0.15)) { tab = t.0 } } label: {
                                VStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        Text(t.1).font(.system(size: 16, weight: tab == t.0 ? .bold : .medium))
                                        Text("\(n)").font(.system(size: 14)).monospacedDigit().foregroundStyle(palette.textSecondary)
                                    }
                                    .foregroundStyle(tab == t.0 ? palette.textPrimary : palette.textSecondary)
                                    Rectangle().fill(tab == t.0 ? AnyShapeStyle(palette.textPrimary) : AnyShapeStyle(Color.clear)).frame(height: 2)
                                }
                                .frame(minHeight: 40)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(tab == t.0 ? .isSelected : [])
                        }
                    }
                }
                if shown.isEmpty {
                    Text(rows.isEmpty ? "No invoice yet. Create one from a delivered load." : "No invoice is \(tabs.first { $0.0 == tab }?.1.lowercased() ?? "here").")
                        .font(.system(size: 15)).foregroundStyle(palette.textSecondary).padding(.vertical, 10)
                } else {
                    VStack(spacing: 0) {
                        ForEach(shown) { r in
                            Rectangle().fill(palette.borderFaint).frame(height: 1)
                            row(r, useLeaves)
                        }
                    }
                }
                if loadError != nil {
                    Text("Refresh failed. The list shows the previous results.")
                        .font(.system(size: 13)).foregroundStyle(Brand.warning)
                }
            }
            .padding(18).modifier(HomePanelMaterial(cornerRadius: 22))
        }
    }

    private func row(_ r: InvoicesAPI.InvoiceRow, _ useLeaves: Bool) -> some View {
        Button { openDetail(r.id, useLeaves) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(r.invoiceNumber).font(.system(size: 16, weight: .bold)).foregroundStyle(palette.textPrimary)
                    if let l = r.loadId { Text("· load \(l)").font(.system(size: 14)).foregroundStyle(palette.textSecondary) }
                    Spacer(minLength: 6)
                    Circle().fill(tint(r)).frame(width: 7, height: 7)
                    Text(word(r)).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.textPrimary)
                }
                HStack {
                    Text("Bill to \(r.customerName ?? "not recorded")").font(.system(size: 14)).foregroundStyle(palette.textSecondary).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(r.total.map { "\(invoiceCurrency(r.currency)) \($0.formatted(.number.precision(.fractionLength(2))))" } ?? "amount not recorded")
                        .font(.system(size: 15, weight: .bold)).monospacedDigit()
                        .foregroundStyle(r.total == nil ? Brand.warning : palette.textPrimary)
                }
                if let saved = issueLog.pending[r.id] {
                    Text(saved.confirmed ? "Issue confirmed" : "Issue not confirmed")
                        .font(.caption.monospaced()).foregroundStyle(saved.confirmed ? Brand.success : Brand.warning)
                }
                Text(dates(r)).font(.system(size: 13)).foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .overlay {
                if useLeaves && leafInvoiceId == r.id {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(LinearGradient.primary, lineWidth: 1.5)
                        .padding(.horizontal, -8)
                }
            }
            .accessibilityAddTraits(useLeaves && leafInvoiceId == r.id ? .isSelected : [])
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func word(_ r: InvoicesAPI.InvoiceRow) -> String {
        switch key(r) {
        case "draft": return "Draft"
        case "sent": return "Sent"
        case "partial": return "Partly paid"
        case "overdue": return "Overdue"
        case "paid": return "Paid"
        case "void": return "Void"
        default: return r.status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    private func tint(_ r: InvoicesAPI.InvoiceRow) -> Color {
        switch key(r) {
        case "paid": return Brand.success
        case "overdue": return Brand.danger
        case "partial", "sent": return Brand.blue
        case "void": return palette.textTertiary
        default: return Brand.warning
        }
    }
    private func dates(_ r: InvoicesAPI.InvoiceRow) -> String {
        func d(_ s: String?) -> String {
            guard let s, let x = parse(s) else { return "not recorded" }
            return x.formatted(.dateTime.month(.abbreviated).day().year())
        }
        var bits = ["Issued \(d(r.issuedAt))", "due \(d(r.dueAt))"]
        if key(r) == "paid" { bits.append("paid \(d(r.paidAt))") }
        else if key(r) == "partial", let b = r.balance { bits.append("\(invoiceCurrency(r.currency)) \(b.formatted(.number.precision(.fractionLength(2)))) still open") }
        return bits.joined(separator: " · ")
    }
    private func parse(_ s: String) -> Date? {
        let a = ISO8601DateFormatter(); a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime]
        return a.date(from: s) ?? b.date(from: s)
    }

    private func openDetail(_ id: Int, _ useLeaves: Bool) {
        if useLeaves { withAnimation(.easeOut(duration: 0.2)) { openedInvoiceId = id }; return }
        guard let pushDetail else { return }
        pushDetail("Invoice") {
            AnyView(ShipperInvoiceDetailBody(invoiceId: id, issueLog: issueLog, permitted: rows.first(where: { $0.id == id })?.canIssue == true, onChanged: { Task { await reloadInPlace() } }))
        }
    }

    private func openCreate() {
        guard let pushDetail else { return }
        pushDetail("New invoice") {
            AnyView(ShipperInvoiceCreateBody(onCreated: { Task { await reloadInPlace() } }))
        }
    }

    private func load() async {
        let request = UUID()
        registerRequest = request
        loading = true
        defer {
            if registerRequest == request { loading = false; hasLoadedOnce = true }
        }
        do {
            var register = InvoiceRegisterPages()
            repeat {
                let page = try await EusoTripAPI.shared.invoices.listInvoices(
                    status: nil, mineAsIssuer: true, limit: 250, offset: register.rows.count)
                guard registerRequest == request else { return }
                if try register.append(page.invoices, total: page.total) { break }
            } while true
            rows = register.rows
            loadError = nil
            loadedAt = Date()
        } catch {
            guard registerRequest == request else { return }
            rows = []
            openedInvoiceId = nil
            loadedAt = nil
            loadError = "Refresh the invoice register."
        }
    }

    private func reloadInPlace() async { await load() }
}


// ============================================================================
// MARK: - 2) Invoice DETAIL (pushed in-stack)
// ============================================================================

struct ShipperInvoiceDetailBody: View {
    @Environment(\.palette) private var palette
    let invoiceId: Int
    @ObservedObject var issueLog: InvoiceIssueLog
    let permitted: Bool
    /// Called after any mutation (send / payment / void) so the parent
    /// list re-fetches.
    let onChanged: () -> Void

    @State private var detail: InvoicesAPI.InvoiceDetail? = nil
    @State private var loading = true
    @State private var loadError: String? = nil

    // Record-payment sheet state
    @State private var showPayment = false
    @State private var paymentAmount: String = ""
    @State private var paymentMethod: String = "ach"
    @State private var paymentReference: String = ""
    @State private var submitting = false
    @State private var actionError: String? = nil
    @State private var sending = false

    private let methods: [(String, String)] = [
        ("ach", "ACH"), ("wire", "Wire"), ("check", "Check"),
        ("card", "Card"), ("factoring", "Factoring"), ("cash", "Cash"), ("other", "Other"),
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.s4) {
                if !sameAccount {
                    Text("Reopen the invoice register.")
                } else if let d = detail {
                    headerBlock(d.header)
                    if let banner = actionError {
                        LifecycleCard(accentDanger: true) {
                            LifecycleSection(label: "CHECK THE RESULT", icon: "exclamationmark.triangle.fill")
                            Text(banner).font(EType.caption).foregroundStyle(palette.textSecondary)
                        }
                    }
                    issueNotConfirmed(d.header)
                    summaryCard(d.header)
                    lineItemsCard(d.lineItems)
                    totalsCard(d.header)
                    if !d.dunningEvents.isEmpty { dunningCard(d.dunningEvents) }
                    if let notes = d.header.notes, !notes.isEmpty { notesCard(notes) }
                    ctaRow(d.header)
                } else if loading {
                    skeleton
                } else if let err = loadError {
                    LifecycleCard(accentDanger: true) {
                        LifecycleSection(label: "COULDN'T LOAD", icon: "exclamationmark.triangle.fill")
                        Text(err).font(EType.caption).foregroundStyle(palette.textSecondary)
                        Button { Task { await load() } } label: {
                            Text("Retry").font(.system(size: 11, weight: .heavy)).tracking(0.6)
                                .foregroundStyle(Color.primary).padding(.horizontal, 14).padding(.vertical, 8)
                                .modifier(EusoOutlinedCTA(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                } else {
                    EusoEmptyState(
                        systemImage: "doc.text",
                        title: "Invoice not found",
                        subtitle: "This invoice is no longer in the ledger."
                    )
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 14).padding(.top, Space.s4)
        }
        .task { await load() }
        .sheet(isPresented: $showPayment) { paymentSheet }
    }

    // MARK: Header

    private func invoiceMoney(_ amount: Double?) -> String {
        guard let value = amount, value.isFinite else { return "—" }
        return invoiceCurrency(detail?.header.currency) + " " + value.formatted(.number.precision(.fractionLength(2)))
    }

    private func headerBlock(_ h: InvoicesAPI.InvoiceRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(h.invoiceNumber)
                    .font(.system(size: 22, weight: .heavy)).foregroundStyle(palette.textPrimary)
                    .monospacedDigit()
                Spacer()
                StatusPill(text: h.status, kind: invoiceStatusKind(h.status))
            }
            Text(dashIfEmpty(h.customerName))
                .font(EType.body).foregroundStyle(palette.textSecondary)
        }
    }

    private func summaryCard(_ h: InvoicesAPI.InvoiceRow) -> some View {
        LifecycleCard(accentGradient: true) {
            LifecycleSection(label: "BALANCE DUE", icon: "creditcard")
            Text(invoiceMoney(h.balance))
                .font(.system(size: 28, weight: .heavy)).foregroundStyle(palette.textPrimary)
                .monospacedDigit()
            HStack(spacing: 10) {
                LifecycleStatTile(label: "TERMS", value: termsLabel(h.terms), icon: "calendar")
                LifecycleStatTile(
                    label: "DUE",
                    value: dueDisplay(h.dueAt),
                    icon: "clock",
                    danger: h.status.lowercased() == "overdue"
                )
            }
        }
    }

    private func lineItemsCard(_ items: [InvoicesAPI.InvoiceLine]) -> some View {
        LifecycleCard {
            LifecycleSection(label: "LINE ITEMS", icon: "list.bullet.rectangle")
            if items.isEmpty {
                Text("No line items on file.").font(EType.caption).foregroundStyle(palette.textTertiary)
            } else {
                ForEach(items) { li in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(dashIfEmpty(li.description))
                                .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                            Spacer(minLength: Space.s2)
                            Text(invoiceMoney(li.amount))
                                .font(EType.bodyStrong).foregroundStyle(palette.textPrimary).monospacedDigit()
                        }
                        Text(lineDetail(li))
                            .font(EType.caption).foregroundStyle(palette.textTertiary)
                    }
                    if li.id != items.last?.id {
                        Divider().overlay(palette.borderFaint)
                    }
                }
            }
        }
    }

    private func lineDetail(_ li: InvoicesAPI.InvoiceLine) -> String {
        let qty = li.qty.map { $0 == $0.rounded() ? String(Int($0)) : String(format: "%.3f", $0) } ?? "—"
        let rate = invoiceMoney(li.rate)
        let taxFlag = li.taxable ? " · taxable" : ""
        return "\(qty) × \(rate)\(taxFlag)"
    }

    private func totalsCard(_ h: InvoicesAPI.InvoiceRow) -> some View {
        LifecycleCard {
            LifecycleSection(label: "TOTALS", icon: "sum")
            LifecycleRow(label: "Subtotal", value: invoiceMoney(h.subtotal))
            LifecycleRow(label: "Tax", value: invoiceMoney(h.tax))
            LifecycleRow(label: "Total", value: invoiceMoney(h.total))
            LifecycleRow(label: "Paid", value: invoiceMoney(h.amountPaid))
            Divider().overlay(palette.borderFaint)
            HStack {
                Text("Balance due").font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                Spacer()
                Text(invoiceMoney(h.balance))
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(h.status.lowercased() == "overdue" ? Brand.danger : palette.textPrimary)
                    .monospacedDigit()
            }
        }
    }

    private func dunningCard(_ events: [InvoicesAPI.DunningEvent]) -> some View {
        LifecycleCard(accentWarning: true) {
            LifecycleSection(label: "DUNNING HISTORY", icon: "bell.badge")
            ForEach(events) { e in
                HStack {
                    Text("Level \(e.level ?? 1) · \(channelLabel(e.channel))")
                        .font(EType.caption).foregroundStyle(palette.textSecondary)
                    Spacer()
                    Text(humanISO(e.sentAt, format: "MMM d"))
                        .font(EType.caption).foregroundStyle(palette.textTertiary)
                }
                if let d = e.daysOverdue, d > 0 {
                    Text("\(d) days past due when sent")
                        .font(.system(size: 10)).foregroundStyle(palette.textTertiary)
                }
            }
        }
    }

    private func channelLabel(_ c: String?) -> String {
        switch (c ?? "").lowercased() {
        case "email": return "Email"
        case "sms": return "SMS"
        case "push": return "Push"
        case "in_app": return "In-app"
        default: return dashIfEmpty(c)
        }
    }

    private func notesCard(_ notes: String) -> some View {
        LifecycleCard {
            LifecycleSection(label: "NOTES", icon: "note.text")
            Text(notes).font(EType.body).foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: CTAs

    @ViewBuilder
    private func ctaRow(_ h: InvoicesAPI.InvoiceRow) -> some View {
        let status = h.status.lowercased()
        let canSend = status == "draft" && permitted
        let canPay = !busy && sameAccount && ["sent", "partial", "overdue"].contains(status) && (h.balance ?? 0) > 0 && loadError == nil
        VStack(spacing: 10) {
            if canSend {
                let paused = !mayIssue
                Button { Task { await attempt(.issue) } } label: {
                    sendLabel
                }.buttonStyle(.plain).disabled(sending || paused).opacity(paused ? 0.45 : 1)
                if paused && !sending {
                    Text(request == nil ? "Check the invoice status to continue." : "Review the original request.").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.textSecondary)
                }
            }
            if canPay {
                Button {
                    paymentAmount = ""
                    paymentReference = ""
                    actionError = nil
                    showPayment = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dollarsign.circle.fill")
                        Text("Record payment")
                    }
                    .font(.system(size: 14, weight: .heavy)).foregroundStyle(LinearGradient.primary)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LinearGradient.primary, lineWidth: 1.5))
                }.buttonStyle(.plain)
            }
            if status == "void" {
                Text("This invoice is void.").font(EType.caption).foregroundStyle(palette.textTertiary)
            }
            if status == "paid" {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Brand.success)
                    Text("Paid in full").font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                }
            }
        }
    }

    private var sendLabel: some View {
        HStack(spacing: 6) {
            if sending { ProgressView().tint(palette.textPrimary) }
            else { Image(systemName: "paperplane.fill") }
            Text(sending ? "Issuing…" : "Issue invoice")
        }
        .font(.system(size: 14, weight: .heavy)).foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .modifier(EusoOutlinedCTA(cornerRadius: 12))
        .opacity(sending ? 0.7 : 1)
    }

    // MARK: Record-payment sheet

    private var paymentSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Space.s4) {
                    if let h = detail?.header {
                        LifecycleCard {
                            LifecycleRow(label: "Invoice", value: h.invoiceNumber)
                            LifecycleRow(label: "Balance due", value: invoiceMoney(h.balance))
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("AMOUNT").font(.system(size: 11, weight: .bold)).tracking(0.8)
                            .foregroundStyle(palette.textTertiary)
                        TextField("0.00", text: $paymentAmount)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 22, weight: .heavy)).foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .background(palette.bgCardSoft)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        if let h = detail?.header, let bal = h.balance {
                            Button { paymentAmount = String(format: "%.2f", bal) } label: {
                                Text("Use full balance · \(invoiceMoney(bal))")
                                    .font(.system(size: 11, weight: .heavy)).foregroundStyle(LinearGradient.primary)
                            }.buttonStyle(.plain)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("METHOD").font(.system(size: 11, weight: .bold)).tracking(0.8)
                            .foregroundStyle(palette.textTertiary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(methods, id: \.0) { m in
                                    Button { paymentMethod = m.0 } label: {
                                        Text(m.1)
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(palette.textPrimary)
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .background(paymentMethod == m.0
                                                        ? AnyShapeStyle(Brand.blue.opacity(0.18))
                                                        : AnyShapeStyle(palette.tintNeutral))
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(LinearGradient.primary, lineWidth: paymentMethod == m.0 ? 1.5 : 0))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("REFERENCE (OPTIONAL)").font(.system(size: 11, weight: .bold)).tracking(0.8)
                            .foregroundStyle(palette.textTertiary)
                        TextField("Check #, wire ref, confirmation…", text: $paymentReference)
                            .font(EType.body).foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .background(palette.bgCardSoft)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                    if let err = actionError {
                        Text(err).font(EType.caption).foregroundStyle(Brand.danger)
                    }
                    Button { Task { await recordPayment() } } label: {
                        HStack(spacing: 6) {
                            if submitting { ProgressView().tint(palette.textPrimary) }
                            Text(submitting ? "Recording…" : "Record payment")
                        }
                        .font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .modifier(EusoOutlinedCTA(cornerRadius: 12))
                        .opacity((submitting || !amountIsValid) ? 0.6 : 1)
                    }.buttonStyle(.plain).disabled(submitting || !amountIsValid)
                }
                .padding(16)
            }
            .background(palette.bgPage.ignoresSafeArea())
            .navigationTitle("Record payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showPayment = false }
                }
            }
        }
        .environment(\.palette, palette)
    }

    private var amountIsValid: Bool {
        guard let h = detail?.header, h.id == invoiceId, h.amountPaid != nil,
              let due = h.balance, let value = Double(paymentAmount.trimmingCharacters(in: .whitespaces)),
              value.isFinite, value > 0, value <= due else { return false }
        return Double(String(format: "%.2f", value)) == value
    }

    // MARK: Actions

    private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            guard let fresh = try await EusoTripAPI.shared.invoices.getInvoice(id: invoiceId),
                  fresh.header.id == invoiceId else {
                detail = nil
                loadError = "Invoice unavailable. Refresh the register."
                return
            }
            detail = fresh
        } catch {
            detail = nil
            showPayment = false
            loadError = "Could not load the invoice. Try again."
        }
    }

    // FB8N and FB8O. A register refresh is never a request receipt.
    @EnvironmentObject private var session: EusoTripSession
    @State private var reviewing = false
    @AccessibilityFocusState private var reviewFocus: Bool
    private var request: InvoiceRequest? { issueLog.pending[invoiceId] }
    private var sameAccount: Bool { session.authenticatedScope == issueLog.scope }
    private var busy: Bool { loading || sending || issueLog.running.contains(invoiceId) }
    private var mayIssue: Bool {
        sameAccount && !issueLog.storageFailed && request == nil &&
        InvoiceIssuePolicy.allowed(permitted: permitted, expected: invoiceId,
            actual: detail?.header.id, status: detail?.header.status,
            busy: busy, failed: loadError != nil)
    }

    private func mayRepeat(_ record: InvoiceRequest) -> Bool {
        guard let row = detail?.header, record.matches(row), !record.sendHeld,
              record.canResend else { return false }
        return sameAccount && permitted && row.status == "draft" && !busy &&
            loadError == nil && !issueLog.storageFailed
    }

    @MainActor private func attempt(_ action: InvoiceAttempt.Action) async {
        guard sameAccount, let row = detail?.header, row.id == invoiceId, !busy,
              !issueLog.storageFailed else { return }
        var record: InvoiceRequest
        switch action {
        case .issue:
            guard mayIssue else { return }
            record = InvoiceRequest(row)
        case .check:
            guard let saved = request, !saved.checkHeld, !saved.confirmed else { return }
            record = saved
        case .resend:
            guard let saved = request, reviewing, mayRepeat(saved) else { return }
            record = saved
        }
        guard issueLog.running.insert(invoiceId).inserted else { return }
        sending = action != .check
        defer { sending = false; issueLog.running.remove(invoiceId) }
        actionError = nil
        if action == .issue {
            do {
                let result = try await EusoTripAPI.shared.invoices.getIssueResult(id: invoiceId, requestId: record.key)
                guard sameAccount, !Task.isCancelled, record.result(result) == .draft, request == nil else {
                    actionError = "Could not verify the draft. Refresh the register."
                    return
                }
            } catch {
                actionError = "Could not check the draft. The request was not sent."
                return
            }
        }
        let index = record.history.count
        record.history.append(InvoiceAttempt(action: action, time: Date()))
        guard issueLog.save(record, for: invoiceId) else { return }
        let api = EusoTripAPI.shared.invoices
        do {
            if action == .check {
                let reply = try await api.getIssueResult(id: invoiceId, requestId: record.key)
                record.history[index].outcome = record.result(reply)
            } else {
                let receipt = try await api.sendInvoice(id: invoiceId, requestId: record.key)
                if receipt.id == invoiceId, receipt.requestId == record.key, receipt.invoiceNumber == record.number,
                   receipt.sent, !receipt.storageDegraded, InvoiceIssuePolicy.issued(receipt.status) {
                    record.history[index].outcome = .confirmed
                }
            }
        } catch EusoTripAPIError.forbidden {
            record.history[index].outcome = .denied
        } catch EusoTripAPIError.httpStatus(403, _) {
            record.history[index].outcome = .denied
        } catch {
            // Keep the durable unknown result. Never infer a refusal from a transport failure.
        }
        guard sameAccount, request?.key == record.key,
              issueLog.save(record, for: invoiceId) else { return }
        if record.confirmed || record.history[index].outcome == .changed {
            reviewing = false
            await load()
            if sameAccount { onChanged() }
        }
    }

    private func attemptText(_ outcome: InvoiceAttempt.Outcome) -> String {
        switch outcome {
        case .unknown: return "No confirmed result"
        case .denied: return "Access denied"
        case .draft: return "Still a draft"
        case .confirmed: return "Issue confirmed"
        case .changed: return "Invoice status changed"
        }
    }

    private func issueLine(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.caption.monospaced()).fixedSize()
                Spacer(minLength: 12)
                Text(value).fixedSize()
            }
            VStack(alignment: .leading) {
                Text(title).font(.caption.monospaced())
                Text(value).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }

    private func issueHistory(_ saved: InvoiceRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            issueLine("Saved", saved.saved.formatted(date: .abbreviated, time: .shortened))
            ForEach(saved.history.indices, id: \.self) { i in
                let event = saved.history[i]
                let label = event.action == .check ? "Check" : event.action == .issue ? "Issue" : "Send again"
                let progress = i == saved.history.count - 1 && issueLog.running.contains(invoiceId)
                let result = progress ? (sending ? "Sending…" : "Checking…") : attemptText(event.outcome)
                issueLine(label, event.time.formatted(date: .abbreviated, time: .shortened) + " · " + result)
                    .foregroundStyle(event.outcome == .confirmed ? Brand.success : Brand.warning)
            }
        }
    }

    private func recoveryButton(_ label: String, disabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label).font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(1)
                .frame(maxWidth: .infinity, minHeight: 48)
                .modifier(EusoOutlinedCTA(cornerRadius: 12))
        }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.5 : 1)
    }

    @ViewBuilder private func issueReview(_ saved: InvoiceRequest, _ h: InvoicesAPI.InvoiceRow) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(saved.sendHeld ? "Cannot send this invoice" : "Issue not confirmed").font(.title2.bold())
            VStack(alignment: .leading, spacing: 12) {
                issueLine("Invoice", saved.number)
                issueLine("Bill to", saved.company == h.shipperCompanyId ? h.customerName ?? "Unavailable" : "Unavailable")
                issueLine("Load", saved.load.map { String($0) } ?? "Unavailable")
                issueLine("Amount", invoiceCurrency(saved.currency) + " " +
                    (saved.total?.formatted(.number.precision(.fractionLength(2))) ?? "Unavailable"))
                Divider()
                issueHistory(saved)
            }.padding(16).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LinearGradient.primary, lineWidth: 1))
        }
    }

    private func reviewActions(_ saved: InvoiceRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if issueLog.storageFailed {
                Text("Could not save the request. Reopen the register.")
            } else if saved.sendHeld || !permitted {
                Text("You do not have permission to issue this invoice.")
            } else if !busy && !saved.canResend && saved.history.last?.outcome != .changed {
                Text("Check the result before you send this request again.")
            } else if !busy && !mayRepeat(saved) {
                Text("The invoice changed. Check the register.")
            } else {
                Text("Send the same request again. EusoTrip checks your access before it issues the invoice.")
            }
            recoveryButton(sending ? "Sending…" : "Send again", disabled: !mayRepeat(saved)) {
                Task { await attempt(.resend) }
            }
            recoveryButton("Not now", disabled: busy) { reviewing = false }
        }
    }

    @ViewBuilder private func issueNotConfirmed(_ h: InvoicesAPI.InvoiceRow) -> some View {
        if issueLog.storageFailed {
            Text("Could not read or save the request. Reopen the register.").foregroundStyle(Brand.warning)
        } else if let saved = request, sameAccount {
            VStack(alignment: .leading, spacing: 12) {
                Text(saved.confirmed ? "ISSUE CONFIRMED" : "ISSUE NOT CONFIRMED")
                    .font(.caption.monospaced()).foregroundStyle(saved.confirmed ? Brand.success : Brand.warning)
                issueHistory(saved)
                if saved.confirmed {
                    recoveryButton("Done", disabled: busy || !InvoiceIssuePolicy.issued(h.status)) {
                        issueLog.save(nil, for: invoiceId)
                    }
                } else {
                    if saved.sendHeld {
                        Text("You do not have permission to issue this invoice.")
                    } else if saved.history.last?.outcome == .changed {
                        Text("The invoice changed. Check the register.")
                    } else if !saved.canResend {
                        Text("Check the result before you send this request again.")
                    }
                    recoveryButton("Check the result", disabled: busy || saved.checkHeld) {
                        Task { await attempt(.check) }
                    }
                    if saved.checkHeld { Text("You do not have access to this result.") }
                    recoveryButton("Review the request", disabled: busy) { reviewing = true }
                        .accessibilityFocused($reviewFocus)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LinearGradient.primary, lineWidth: 1))
            .sheet(isPresented: $reviewing, onDismiss: { reviewFocus = true }) {
                if let current = request, sameAccount {
                    GeometryReader { bounds in
                        ScrollView {
                            if bounds.size.width >= 700 {
                                HStack(alignment: .top, spacing: 48) {
                                    issueReview(current, h).frame(maxWidth: .infinity)
                                    reviewActions(current).frame(maxWidth: .infinity).padding(.top, 44)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 24) {
                                    issueReview(current, h)
                                    reviewActions(current)
                                }
                            }
                        }.padding(24)
                    }.interactiveDismissDisabled(busy)
                }
            }
        }
    }

    private func recordPayment() async {
        guard sameAccount, !busy, !submitting, amountIsValid, let previous = detail?.header.amountPaid,
              let v = Double(paymentAmount.trimmingCharacters(in: .whitespaces)) else { return }
        submitting = true
        actionError = nil
        defer { submitting = false }
        do {
            _ = try await EusoTripAPI.shared.invoices.recordPayment(
                id: invoiceId,
                amount: v,
                expectedAmountPaid: previous,
                method: paymentMethod,
                reference: paymentReference.isEmpty ? nil : paymentReference
            )
            showPayment = false
            await load()
            onChanged()
        } catch {
            actionError = "Check the payment record before you try again."
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            ForEach(0..<3, id: \.self) { _ in
                LifecycleCard {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4).fill(palette.tintNeutral).frame(height: 12)
                    }
                }
            }
        }
        .redacted(reason: .placeholder)
    }
}

// ============================================================================
// MARK: - 3) CREATE flow (pushed in-stack)
// ============================================================================

struct ShipperInvoiceCreateBody: View {
    @Environment(\.palette) private var palette
    /// Called after a successful create so the list re-fetches. The
    /// pushed layer is dismissed by the shared back bar.
    let onCreated: () -> Void

    // Source picker
    @State private var loads: [ShipperAPI.MyLoad] = []
    @State private var loadsLoading = true
    @State private var loadsError: String? = nil
    @State private var selectedLoad: ShipperAPI.MyLoad? = nil

    // Line items + terms + notes
    @State private var lineItems: [InvoicesAPI.NewLineItem] = []
    @State private var terms: String = "net30"
    @State private var taxRatePct: String = ""
    @State private var notes: String = ""
    @State private var sendNow: Bool = false

    // New-line entry
    @State private var newDesc: String = ""
    @State private var newQty: String = "1"
    @State private var newRate: String = ""
    @State private var newTaxable: Bool = false

    // Submit
    @State private var submitting = false
    @State private var submitError: String? = nil
    @State private var created: InvoicesAPI.CreateResult? = nil

    private let termOptions: [(String, String)] = [
        ("due_on_receipt", "On receipt"),
        ("net15", "Net 15"), ("net30", "Net 30"), ("net45", "Net 45"),
        ("net60", "Net 60"), ("net90", "Net 90"),
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.s4) {
                if let c = created {
                    successCard(c)
                } else {
                    sourceCard
                    lineItemsCard
                    addLineCard
                    termsCard
                    notesCard
                    if let err = submitError {
                        LifecycleCard(accentDanger: true) {
                            LifecycleSection(label: "COULDN'T CREATE", icon: "exclamationmark.triangle.fill")
                            Text(err).font(EType.caption).foregroundStyle(palette.textSecondary)
                        }
                    }
                    submitButton
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 14).padding(.top, Space.s4)
        }
        .task { await loadSources() }
    }

    // MARK: Source picker (load → derives customer + line haul server-side)

    private var sourceCard: some View {
        LifecycleCard {
            LifecycleSection(label: "BILL FOR (OPTIONAL)", icon: "shippingbox")
            Text("Select a delivered load to fill in the customer and freight charge, or add line items manually.")
                .font(EType.caption).foregroundStyle(palette.textTertiary)
            if loadsLoading {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 8).fill(palette.tintNeutral).frame(height: 40)
                        .redacted(reason: .placeholder)
                }
            } else if let err = loadsError {
                Text(err).font(EType.caption).foregroundStyle(Brand.danger)
            } else if loads.isEmpty {
                Text("No loads available to bill. Add line items below instead.")
                    .font(EType.caption).foregroundStyle(palette.textTertiary)
            } else {
                ForEach(loads.prefix(20)) { l in
                    Button { selectLoad(l) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.loadNumber)
                                    .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                                Text("\(l.origin) → \(l.destination)")
                                    .font(EType.caption).foregroundStyle(palette.textTertiary)
                            }
                            Spacer()
                            if selectedLoad?.id == l.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(LinearGradient.primary)
                            } else {
                                Image(systemName: "circle").foregroundStyle(palette.textTertiary)
                            }
                        }
                        .padding(.vertical, 8)
                    }.buttonStyle(.plain)
                    if l.id != loads.prefix(20).last?.id { Divider().overlay(palette.borderFaint) }
                }
            }
        }
    }

    private var lineItemsCard: some View {
        LifecycleCard {
            LifecycleSection(label: "LINE ITEMS", icon: "list.bullet.rectangle")
            if lineItems.isEmpty {
                Text(selectedLoad == nil
                     ? "Add at least one line item, or select a load above to include its freight charge."
                     : "The freight charge comes from the selected load. Add other line items below if needed.")
                    .font(EType.caption).foregroundStyle(palette.textTertiary)
            } else {
                ForEach(lineItems) { li in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(li.description.isEmpty ? "—" : li.description)
                                .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                            Text("\(formatQty(li.qty)) × \(usd2(li.rate, allowZero: true))\(li.taxable ? " · taxable" : "")")
                                .font(EType.caption).foregroundStyle(palette.textTertiary)
                        }
                        Spacer()
                        Text(usd2(li.qty * li.rate, allowZero: true))
                            .font(EType.bodyStrong).foregroundStyle(palette.textPrimary).monospacedDigit()
                        Button { lineItems.removeAll { $0.id == li.id } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(Brand.danger)
                        }.buttonStyle(.plain)
                    }
                    if li.id != lineItems.last?.id { Divider().overlay(palette.borderFaint) }
                }
                Divider().overlay(palette.borderFaint)
                HStack {
                    Text("Subtotal").font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(usd2(subtotal, allowZero: true))
                        .font(.system(size: 16, weight: .heavy)).foregroundStyle(palette.textPrimary).monospacedDigit()
                }
            }
        }
    }

    private var addLineCard: some View {
        LifecycleCard {
            LifecycleSection(label: "ADD LINE ITEM", icon: "plus")
            TextField("Description (e.g. Detention, Lumper fee)", text: $newDesc)
                .font(EType.body).foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(palette.bgCardSoft).clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("QTY").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textTertiary)
                    TextField("1", text: $newQty)
                        .keyboardType(.decimalPad)
                        .font(EType.body).foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(palette.bgCardSoft).clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("RATE").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textTertiary)
                    TextField("0.00", text: $newRate)
                        .keyboardType(.decimalPad)
                        .font(EType.body).foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(palette.bgCardSoft).clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
            }
            Toggle(isOn: $newTaxable) {
                Text("Taxable").font(EType.body).foregroundStyle(palette.textPrimary)
            }.tint(Brand.blue)
            Button { addLine() } label: {
                Text("Add line")
                    .font(.system(size: 13, weight: .heavy)).foregroundStyle(LinearGradient.primary)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LinearGradient.primary, lineWidth: 1.5))
            }.buttonStyle(.plain).disabled(!newLineValid).opacity(newLineValid ? 1 : 0.5)
        }
    }

    private var termsCard: some View {
        LifecycleCard {
            LifecycleSection(label: "TERMS", icon: "calendar")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(termOptions, id: \.0) { t in
                        Button { terms = t.0 } label: {
                            Text(t.1)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(terms == t.0 ? .white : palette.textPrimary)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(terms == t.0
                                            ? AnyShapeStyle(LinearGradient.primary)
                                            : AnyShapeStyle(palette.tintNeutral))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Text("Tax rate %").font(EType.caption).foregroundStyle(palette.textSecondary)
                Spacer()
                TextField("0", text: $taxRatePct)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                    .frame(width: 70)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(palette.bgCardSoft).clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
        }
    }

    private var notesCard: some View {
        LifecycleCard {
            LifecycleSection(label: "NOTES (OPTIONAL)", icon: "note.text")
            TextField("Memo for the customer…", text: $notes, axis: .vertical)
                .lineLimit(2...5)
                .font(EType.body).foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(palette.bgCardSoft).clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            Toggle(isOn: $sendNow) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Issue invoice now").font(EType.body).foregroundStyle(palette.textPrimary)
                }
            }.tint(Brand.blue)
        }
    }

    private var submitButton: some View {
        Button { Task { await submit() } } label: {
            HStack(spacing: 6) {
                if submitting { ProgressView().tint(palette.textPrimary) }
                Image(systemName: sendNow ? "paperplane.fill" : "doc.badge.plus")
                Text(submitting ? "Creating…" : (sendNow ? "Create and issue" : "Create draft"))
            }
            .font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity).padding(.vertical, 15)
            .modifier(EusoOutlinedCTA(cornerRadius: 12))
            .opacity((submitting || !canSubmit) ? 0.6 : 1)
        }.buttonStyle(.plain).disabled(submitting || !canSubmit)
    }

    private func successCard(_ c: InvoicesAPI.CreateResult) -> some View {
        VStack(spacing: Space.s4) {
            LifecycleCard(accentGradient: true) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Brand.success)
                    Text("Invoice created").font(EType.title).foregroundStyle(palette.textPrimary)
                }
                LifecycleRow(label: "Number", value: c.invoiceNumber)
                LifecycleRow(label: "Status", value: c.status.uppercased())
                LifecycleRow(label: "Total", value: usd2(c.total, allowZero: true))
                if c.storageDegraded == true {
                    Text("Invoice PDF unavailable. Open the invoice to check its status.")
                        .font(EType.caption).foregroundStyle(Brand.warning)
                } else if c.sent == true {
                    Text("Invoice issued.")
                        .font(EType.caption).foregroundStyle(palette.textSecondary)
                }
            }
            Text("Tap back to return to the ledger.")
                .font(EType.caption).foregroundStyle(palette.textTertiary)
        }
    }

    // MARK: Derived

    private var subtotal: Double { lineItems.reduce(0) { $0 + $1.qty * $1.rate } }

    private var newLineValid: Bool {
        guard !newDesc.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard let q = Double(newQty), q > 0 else { return false }
        guard Double(newRate) != nil else { return false }
        return true
    }

    /// Server requires a load/settlement OR explicit line items. We mirror
    /// that here so the button only enables when the server would accept.
    private var canSubmit: Bool {
        selectedLoad != nil || !lineItems.isEmpty
    }

    private func formatQty(_ q: Double) -> String {
        q == q.rounded() ? String(Int(q)) : String(format: "%.3f", q)
    }

    // MARK: Actions

    private func selectLoad(_ l: ShipperAPI.MyLoad) {
        selectedLoad = (selectedLoad?.id == l.id) ? nil : l
    }

    private func addLine() {
        guard newLineValid, let q = Double(newQty), let r = Double(newRate) else { return }
        lineItems.append(.init(
            description: newDesc.trimmingCharacters(in: .whitespaces),
            qty: q, rate: r, taxable: newTaxable
        ))
        newDesc = ""; newQty = "1"; newRate = ""; newTaxable = false
    }

    private func loadSources() async {
        loadsLoading = true
        loadsError = nil
        defer { loadsLoading = false }
        do {
            let fetched = try await EusoTripAPI.shared.shipper.getMyLoads(status: "delivered", limit: 30)
            loads = fetched
        } catch {
            loadsError = "Could not load delivered loads. Try again."
        }
    }

    private func submit() async {
        guard canSubmit else { return }
        submitting = true
        submitError = nil
        defer { submitting = false }
        // `shippers.getMyLoads` returns id as "load_<n>" — strip the
        // prefix to the bare numeric load id the invoices router expects.
        // Matches the convention in 228_ShipperBOLs.
        let loadIdInt = selectedLoad.flatMap {
            Int($0.id.replacingOccurrences(of: "load_", with: ""))
        }
        let taxRate = (Double(taxRatePct) ?? 0) / 100.0
        do {
            let res = try await EusoTripAPI.shared.invoices.createInvoice(
                loadId: loadIdInt,
                terms: terms,
                taxRate: max(0, min(1, taxRate)),
                lineItems: lineItems.isEmpty ? nil : lineItems,
                notes: notes.isEmpty ? nil : notes,
                autoSend: sendNow
            )
            created = res
            onCreated()
        } catch {
            submitError = "Could not confirm creation. Check the invoice register before you try again."
        }
    }
}

// MARK: - Previews

#Preview("437 · Invoices · Night") {
    ShipperInvoicesScreen(theme: Theme.dark).environmentObject(EusoTripSession())
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}
#Preview("437 · Invoices · Day") {
    ShipperInvoicesScreen(theme: Theme.light).environmentObject(EusoTripSession())
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}

private func invoiceCurrency(_ raw: String?) -> String {
    let code = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
    return code.count == 3 && code.allSatisfy({ $0.isASCII && $0.isLetter }) ? code : "Currency unavailable"
}

struct InvoiceAttempt: Codable, Equatable {
    enum Action: String, Codable { case issue, check, resend }
    enum Outcome: String, Codable { case unknown, denied, draft, confirmed, changed }
    let action: Action
    var outcome: Outcome = .unknown
    let time: Date
}

struct InvoiceRequest: Codable, Equatable {
    let id: Int
    let key: UUID
    let number: String
    let company: Int?
    let load: Int?
    let total: Double?
    let currency: String?
    let saved: Date
    var history: [InvoiceAttempt] = []
    var sendHeld: Bool { history.contains { $0.action != .check && $0.outcome == .denied } }
    var checkHeld: Bool { history.contains { $0.action == .check && $0.outcome == .denied } }
    var confirmed: Bool { history.last?.outcome == .confirmed }

    init(_ row: InvoicesAPI.InvoiceRow) {
        id = row.id
        key = UUID()
        number = row.invoiceNumber
        company = row.shipperCompanyId
        load = row.loadId
        total = row.total
        currency = row.currency
        saved = Date()
    }

    var canResend: Bool {
        guard !sendHeld, !confirmed, let last = history.last, last.outcome != .changed else { return false }
        // A separate refusal to read does not grant or revoke write access.
        return checkHeld || (last.action == .check && last.outcome == .draft)
    }

    func matches(_ row: InvoicesAPI.InvoiceRow) -> Bool {
        id == row.id && number == row.invoiceNumber && company == row.shipperCompanyId &&
        load == row.loadId && total == row.total && currency == row.currency
    }

    func result(_ reply: InvoicesAPI.IssueResult) -> InvoiceAttempt.Outcome {
        guard reply.id == id, reply.requestId == key else { return .unknown }
        if reply.confirmed && !reply.canRetry && InvoiceIssuePolicy.issued(reply.status) { return .confirmed }
        if reply.status == "draft" && !reply.confirmed && reply.canRetry { return .draft }
        if !reply.canRetry && (reply.status == "void" || InvoiceIssuePolicy.issued(reply.status)) { return .changed }
        return .unknown
    }
}

struct InvoiceRequestStore {
    let file: URL

    static func name(user: String, company: String?, role: String) throws -> String {
        let identity = try JSONEncoder().encode([user, company, role])
        return SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }

    func read() throws -> [Int: InvoiceRequest] {
        do {
            let rows = try JSONDecoder().decode([Int: InvoiceRequest].self, from: Data(contentsOf: file))
            guard rows.allSatisfy({ $0.key > 0 && $0.key == $0.value.id && !$0.value.history.isEmpty })
            else { throw CocoaError(.fileReadCorruptFile) }
            return rows
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return [:]
        }
    }

    func write(_ value: [Int: InvoiceRequest], replacing previous: [Int: InvoiceRequest]) throws {
        guard try read() == previous else { throw CocoaError(.fileWriteUnknown) }
        let bytes = try JSONEncoder().encode(value)
        #if os(iOS)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: file, options: .atomic)
        #endif
    }
}

@MainActor
final class InvoiceIssueLog: ObservableObject {
    @Published private(set) var pending: [Int: InvoiceRequest] = [:]
    @Published var running: Set<Int> = []
    @Published private(set) var storageFailed = false
    let scope: EusoTripSession.AuthenticatedScope
    private var store: InvoiceRequestStore?

    init(scope: EusoTripSession.AuthenticatedScope) {
        self.scope = scope
        do {
            let name = try InvoiceRequestStore.name(user: scope.userID, company: scope.companyID, role: scope.role)
            var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true).appendingPathComponent("InvoiceRequests", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            let storage = InvoiceRequestStore(file: folder.appendingPathComponent(name))
            pending = try storage.read()
            store = storage
        } catch { storageFailed = true }
    }

    @discardableResult
    func save(_ request: InvoiceRequest?, for id: Int) -> Bool {
        guard let store, !storageFailed else { return false }
        var updated = pending
        updated[id] = request
        do {
            try store.write(updated, replacing: pending)
            pending = updated
            return true
        } catch {
            storageFailed = true
            return false
        }
    }
}

private final class NetworkReachabilityProbe: ObservableObject {
    @Published var isOnline = true
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.isOnline = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "invoice.network"))
    }
    deinit { monitor.cancel() }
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

private enum InvoiceIssuePolicy {
    static func allowed(permitted: Bool, expected: Int, actual: Int?, status: String?,
                        busy: Bool, failed: Bool) -> Bool {
        permitted && expected > 0 && actual == expected && status?.lowercased() == "draft"
            && !busy && !failed
    }

    static func issued(_ status: String) -> Bool {
        ["sent", "partial", "overdue", "paid"].contains(status.lowercased())
    }
}

private struct InvoiceRegisterPages {
    private(set) var rows = [InvoicesAPI.InvoiceRow]()
    private var seen = Set<Int>()
    private var expected: Int?

    mutating func append(_ page: [InvoicesAPI.InvoiceRow], total: Int) throws -> Bool {
        guard expected == nil || expected == total,
              rows.count + page.count <= total,
              !page.isEmpty || rows.count == total,
              page.allSatisfy({ seen.insert($0.id).inserted }) else {
            throw EusoTripAPIError.empty
        }
        expected = total
        rows.append(contentsOf: page)
        return rows.count == total
    }
}
