//
//  393_CatalystDocumentIngest.swift
//  EusoTrip — Catalyst · Document Ingest (carrier-side AI document intake).
//
//  Verbatim iOS port of "03 Catalyst/Code/393_CatalystDocumentIngest.swift"
//  into the house Shell + BottomNav chrome. CARRIER-SIDE.
//
//  AI document intake: an auto-classified-rate hero (% of docs today
//  auto-extracted), a classifyDocument ingest-queue card of rows by type
//  (BOL · RATECON · POD · LUMPER · SCALE) with per-doc confidence, a
//  bulkExtractLoads source strip, and the classifyDocument CTA. Cross-mode
//  parity gap fill — Rail (590) and Vessel (693) had Document Ingest
//  surfaces; the Truck Catalyst band had none against the mode-agnostic
//  aiDocProcessor router. Docked under DISPATCH.
//
//  PERSONA: CATALYST — Aurora Freight Lines · USDOT 3 482 119. Source docs
//  from shipper Eusorone Technologies (DU) and driver Michael Eusorone (ME)
//  at the dock.
//
//  WIRING MANIFEST (Code/ spec · aiDocProcessor.ts):
//    • aiDocProcessor.classifyDocument (aiDocProcessor.ts:15) — queue rows
//      + mutation · CTA.
//    • aiDocProcessor.bulkExtractLoads (aiDocProcessor.ts:45) — extraction
//      strip.
//    • aiDocProcessor.enhanceBolPhoto (aiDocProcessor.ts:80) — POD/BOL row.
//
//  LIVE WIRING (zero-fallback purge · 2026-06-09 · audit M6): the queue
//  rows AND the hero counters both hydrate from the real
//  `documentManagement.getDocuments` (EusoTripAPI.swift:7830) with do/catch
//  + a surfaced loadError and honest empty states. NO seed rows remain.
//  Per-row OCR confidence has no live source on mobile (aiDocProcessor.*
//  unbound) — the right column shows the document's REAL status instead.
//  The classify CTA uses the typed documentManagement.classifyDocument
//  mutation already shipped in EusoTripAPI.swift and refreshes this queue.
//
//  Powered by ESANG AI™.
//

import SwiftUI
import UniformTypeIdentifiers

struct CatalystDocumentIngestScreen: View {
    @EnvironmentObject private var session: EusoTripSession
    let theme: Theme.Palette

    init(theme: Theme.Palette) { self.theme = theme }

    var body: some View {
        Shell(theme: theme) {
            DocumentIngestBody_393()
                .id(session.authenticatedScope)
        } nav: {
            BottomNav(
                leading: catalystNavLeading_393(),
                trailing: catalystNavTrailing_393(),
                orbState: .idle
            )
        }
    }
}

private func catalystNavLeading_393() -> [NavSlot] {
    [NavSlot(label: "Home",     systemImage: "house",                          isCurrent: false),
     NavSlot(label: "Dispatch", systemImage: "shippingbox.and.arrow.backward", isCurrent: false)]
}

private func catalystNavTrailing_393() -> [NavSlot] {
    [NavSlot(label: "Fleet", systemImage: "truck.box",          isCurrent: false),
     NavSlot(label: "Me",    systemImage: "person.crop.circle", isCurrent: true)]
}

// MARK: - Body

private struct DocumentIngestBody_393: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme

    // Live state — empty/zero until documentManagement.getDocuments answers.
    // No seed rows, no seeded hero figures (zero-fallback purge · audit M6).
    @State private var rows: [IngestRow_393] = []
    @State private var readPct: Int = 0
    @State private var totalDocs: Int = 0
    @State private var readProposals: Int = 0
    @State private var awaitingRead: Int = 0
    @State private var notRead: Int = 0
    @State private var syncedAgo: String = "—"

    @State private var loading: Bool = true
    @State private var loadError: String? = nil
    @State private var hydrated: Bool = false
    @State private var classifying: Bool = false
    @State private var classifyMessage: String? = nil
    @State private var classifyError: String? = nil
    @EnvironmentObject private var session: EusoTripSession
    @State private var showScan = false
    @State private var scanRunning = false
    @State private var request = UUID()

    private var classifiableRows: [IngestRow_393] {
        rows.filter { row in
            ["pending", "not_attempted", "scanner_unavailable", "nothing_read", "unreadable_type"].contains(row.rawStatus)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            topBar_393
            titleBlock_393
            IridescentHairline()
                .padding(.horizontal, -20)

            if let err = loadError {
                LifecycleCard(accentDanger: true) {
                    HStack {
                        Text(err).font(EType.caption).foregroundStyle(Brand.danger)
                        Spacer(minLength: 0)
                        Button { Task { await loadAll() } } label: {
                            Text("Retry").font(.system(size: 11, weight: .heavy)).foregroundStyle(Brand.danger)
                        }.buttonStyle(.plain)
                    }
                }
            }

            heroCard_393

            sectionEyebrow_393("DOCUMENT QUEUE")
            queueCard_393

            if hydrated { sourceStrip_393 }

            CTAButton(
                title: classifying ? "Classifying…" : "Classify queued documents",
                action: { Task { await classifyQueuedDocuments() } },
                trailingIcon: "wand.and.stars",
                subtitle: !hydrated ? nil : classifiableRows.isEmpty
                    ? "No queued documents need classification"
                    : "\(classifiableRows.count) document\(classifiableRows.count == 1 ? "" : "s") ready"
            )
            .disabled(classifying || scanRunning || classifiableRows.isEmpty)
            .opacity(classifiableRows.isEmpty ? 0.65 : 1)

            classifyFeedback_393

            provenanceFootnote_393

            Color.clear.frame(height: 96)
        }
        .padding(.horizontal, 20)
        .padding(.top, 56)
        .task { await loadAll() }
        .onReceive(NotificationCenter.default.publisher(for: .esangRefreshSurface)) { _ in
            Task { await loadAll() }
        }
    }

    // MARK: TopBar

    private var topBar_393: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 4) {
                Image("EusoTripLogo").resizable().scaledToFit().frame(width: 12, height: 12)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(LinearGradient.diagonal)
                Text("CATALYST · DOCUMENT INGEST")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(LinearGradient.diagonal)
            }
            Spacer(minLength: 0)
            Text("AI OCR")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(palette.textTertiary)
        }
    }

    private var titleBlock_393: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Document Ingest")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(palette.textPrimary)
                Text("Document intake · Live queue")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Button { showScan = true } label: {
                Text("SCAN DOCUMENT").font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(palette.textPrimary).padding(.horizontal, 14).frame(minHeight: 44)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LinearGradient.diagonal, lineWidth: 1.2))
            }
            .buttonStyle(.plain)
        }
        .disabled(scanRunning || classifying)
        .fullScreenCover(isPresented: $showScan, onDismiss: { Task { await loadAll() } }) {
            EusoScanDocumentView(running: $scanRunning, completed: { await loadAll() }).background(palette.bgPage.ignoresSafeArea())
        }
    }

    // MARK: Hero — auto-classified rate today

    private var heroCard_393: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DOCUMENT READ COVERAGE")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.textTertiary)
                Spacer(minLength: 0)
                // "live" badge is earned: only after a real hydrate succeeds.
                Text(loading ? "Loading" : (hydrated ? "Loaded" : "Unavailable"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(hydrated ? Brand.success : palette.textTertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(hydrated ? Brand.success.opacity(0.14) : palette.bgCardSoft))
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(hydrated && totalDocs > 0 ? "\(readPct)%" : "—")
                    .font(.system(size: 30, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.64)
                    .monospacedDigit()
                    .foregroundStyle(LinearGradient.diagonal)
                Text(hydrated ? "of \(totalDocs) loaded" : "of — loaded")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.textSecondary)
            }
            Text(hydrated
                 ? "\(readProposals) proposals read · \(awaitingRead) awaiting read · \(notRead) not read"
                 : "—")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.textSecondary)
            Text(syncedAgo)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(0.4)
                .foregroundStyle(palette.textTertiary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgCard)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Brand.blue.opacity(0.55), Brand.magenta.opacity(0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Ingest queue card

    private var queueCard_393: some View {
        VStack(spacing: 0) {
            if loading && rows.isEmpty {
                Text("Loading documents…")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else if loadError != nil {
                EmptyView()
            } else if rows.isEmpty {
                EusoEmptyState(
                    systemImage: "doc.viewfinder",
                    title: "No documents in the queue",
                    subtitle: "No uploaded documents."
                )
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, d in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(d.type.replacingOccurrences(of: "_", with: " "))
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 78, alignment: .leading)
                        Text(d.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Text(d.confidence)
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(d.ok ? Brand.success : Brand.warning)
                    }
                    .padding(.vertical, 9)
                    if idx != rows.count - 1 {
                        Rectangle()
                            .fill(palette.borderFaint)
                            .frame(height: 1)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgCard)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(palette.borderFaint, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    // MARK: Source strip — document sources

    private var sourceStrip_393: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SOURCES")
                .font(.system(size: 11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(palette.textTertiary)
            Text("Dock photos from drivers and portal uploads appear in this queue")
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
            Text("\(totalDocs) loaded document\(totalDocs == 1 ? "" : "s") · \(readProposals) read proposals · \(awaitingRead) awaiting read · \(notRead) not read")
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.blue.opacity(0.06))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(Brand.blue.opacity(0.18), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    @ViewBuilder
    private var classifyFeedback_393: some View {
        if let classifyMessage {
            Text(classifyMessage)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Brand.success)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        if let classifyError {
            Text(classifyError)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Brand.warning)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Provenance footnote

    private var provenanceFootnote_393: some View {
        Text("DOCUMENT QUEUE")
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(palette.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: Section eyebrow helper

    private func sectionEyebrow_393(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(1.0)
            .foregroundStyle(palette.textTertiary)
    }

    // MARK: Network — documentManagement.getDocuments, surfaced errors

    private func loadAll() async {
        let key = UUID()
        request = key
        loading = true
        loadError = nil
        defer { if request == key { loading = false } }

        do {
            let resp = try await EusoTripAPI.shared.documentManagement.getDocuments(page: 1, pageSize: 50)
            guard key == request, !Task.isCancelled else { return }
            let docs = resp.documents
            let total = docs.count

            let read = docs.filter { $0.extraction?.status.lowercased() == "read" }.count
            let unreadStates: Set<String> = ["scanner_unavailable", "nothing_read", "unreadable_type"]
            let unread = docs.filter { doc in
                guard let status = doc.extraction?.status.lowercased() else { return false }
                return unreadStates.contains(status)
            }.count
            let waiting = max(0, total - read - unread)
            let pct = total > 0 ? Int((Double(read) / Double(total) * 100.0).rounded()) : 0

            self.rows = docs.map { mapRow_393($0) }
            self.totalDocs = total
            self.readProposals = read
            self.awaitingRead = waiting
            self.notRead = unread
            self.readPct = pct
            self.syncedAgo = "Updated at \(Date().formatted(date: .omitted, time: .shortened))"
            self.hydrated = true
        } catch {
            guard key == request, !Task.isCancelled else { return }
            self.rows = []
            self.totalDocs = 0
            self.readProposals = 0
            self.awaitingRead = 0
            self.notRead = 0
            self.hydrated = false
            self.syncedAgo = "—"
            self.loadError = "The document list did not load. Select Retry."
        }
    }

    private func classifyQueuedDocuments() async {
        guard !classifying, !scanRunning, let owner = session.authenticatedScope else { return }
        let targets = classifiableRows
        guard !targets.isEmpty else {
            classifyError = "No queued documents need classification."
            return
        }
        classifying = true
        classifyError = nil
        classifyMessage = nil
        defer { classifying = false }

        var successes = 0
        var failures: [String] = []
        for row in targets {
            guard session.authenticatedScope == owner else { return }
            do {
                let result = try await EusoTripAPI.shared.documentManagement.classifyDocument(documentId: row.id)
                if result.confirmedType(for: row.id) != nil {
                    successes += 1
                } else {
                    failures.append("Check the scan result for \(row.detail).")
                }
            } catch {
                failures.append("Scan status is unknown for \(row.detail). Check the document list.")
            }
        }

        await loadAll()
        if successes > 0 {
            classifyMessage = "Read \(successes) document\(successes == 1 ? "" : "s"). Review every proposed value before filing."
        }
        if !failures.isEmpty {
            classifyError = failures.prefix(2).joined(separator: "\n")
        }
    }

    /// Map one live `documentManagement.getDocuments` record to a queue row.
    /// Right column is the document's real status — per-row OCR confidence
    /// has no live source on mobile, so it is never invented.
    private func mapRow_393(_ d: DocumentManagementAPI.Document) -> IngestRow_393 {
        let status = d.extraction?.status.lowercased() ?? "not_attempted"
        let statusLabel = status.replacingOccurrences(of: "_", with: " ")
        let confidence = d.extraction?.fieldConfidence.flatMap { (0...1).contains($0) && status == "read" ? $0 : nil }.map { "\(Int(($0 * 100).rounded()))% · \(statusLabel)" }
            ?? statusLabel
        let ok = status == "read"
        let typeTag = String((d.type.replacingOccurrences(of: "_", with: " ")).uppercased().prefix(9))
        return IngestRow_393(
            id: d.id,
            type: typeTag.isEmpty ? "DOC" : typeTag,
            detail: d.name,
            confidence: confidence,
            rawStatus: status,
            ok: ok
        )
    }
}

// MARK: - Ingest queue row model (built from live records only)

private struct IngestRow_393: Identifiable, Equatable {
    let id: String
    let type: String
    let detail: String
    let confidence: String
    let rawStatus: String
    let ok: Bool
}

// MARK: - Previews

#Preview("393 · Catalyst · Document Ingest · Night") {
    CatalystDocumentIngestScreen(theme: Theme.dark)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

#Preview("393 · Catalyst · Document Ingest · Afternoon") {
    CatalystDocumentIngestScreen(theme: Theme.light)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}


// MARK: - W1FB08t · Scan document (upload, read, save) with Leave while scanning?

struct EusoScanDocumentView: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: EusoTripSession

    @Binding var running: Bool
    let completed: () async -> Void
    private enum Phase: Equatable { case idle, reading, saved(String?), failed(String) }
    @State private var phase: Phase = .idle
    @State private var fileName: String? = nil
    @State private var fileSize: Int = 0
    @State private var picking = false
    @State private var askLeave = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Button { if phase == .reading { askLeave = true } else { dismiss() } } label: {
                    HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 12)); Text("BACK") }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1)
                        .foregroundStyle(palette.textSecondary).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                Text("Scan document").font(.system(size: 30, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("EACH FILE IS UPLOADED TO BE READ AND SAVED")
                    .font(.system(size: 10, design: .monospaced)).tracking(1).foregroundStyle(palette.textSecondary)
                if let fileName {
                    card {
                        HStack(spacing: 12) {
                            Image(systemName: "doc").font(.system(size: 18)).foregroundStyle(Brand.blue)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(fileName).font(.system(size: 15, weight: .semibold, design: .monospaced)).lineLimit(1)
                                Text("\(ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)) · from Files")
                                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.textSecondary)
                            }
                        }
                    }
                }
                switch phase {
                case .idle:
                    EmptyView()
                case .reading:
                    card {
                        HStack {
                            Text("READING").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1).foregroundStyle(Brand.blue)
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                        Text("Reading \(fileName ?? "the document").").font(.system(size: 16))
                        Text("Leaving does not stop the scan. The document may still be saved.")
                            .font(.system(size: 15)).foregroundStyle(palette.textSecondary)
                    }
                case .saved(let type):
                    card {
                        Text("SAVED").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1).foregroundStyle(Brand.success)
                        Text("\(fileName ?? "The document") is saved\(type.map { " and read as \($0)" } ?? "").")
                            .font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                        Text(type == nil ? "The file is saved. Check the document list for scan results." : "Review every proposed value before filing.").font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                    }
                case .failed(let why):
                    card {
                        Text("CHECK UPLOAD").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1).foregroundStyle(Brand.warning)
                        Text(why).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { picking = true } label: {
                    Text(fileName == nil ? "CHOOSE A FILE" : "SCAN ANOTHER")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(1.4)
                        .foregroundStyle(phase == .reading ? palette.textTertiary : palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(phase == .reading ? AnyShapeStyle(palette.borderFaint) : AnyShapeStyle(LinearGradient.diagonal), lineWidth: 1.5))
                }
                .buttonStyle(.plain).disabled(phase == .reading)
                if phase == .reading {
                    Text("One scan at a time").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.textSecondary)
                }
            }
            .padding(20)
        }
        .foregroundStyle(palette.textPrimary)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .jpeg, .png, .heic]) { result in
            switch result {
            case .success(let url): Task { await scan(url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    phase = .failed("The file did not open. Select the file again.")
                }
            }
        }
        .sheet(isPresented: $askLeave) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Leave while scanning?").font(.system(size: 22, weight: .bold))
                Text("Leaving does not stop the scan. \(fileName ?? "The document") may still be saved.")
                    .font(.system(size: 15)).foregroundStyle(palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                Button { askLeave = false } label: {
                    Text("STAY").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(1.4)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LinearGradient.diagonal, lineWidth: 1.5))
                }.buttonStyle(.plain)
                Button { askLeave = false; dismiss() } label: {
                    Text("LEAVE").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(1.4)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.borderSoft, lineWidth: 1))
                }.buttonStyle(.plain)
            }
            .padding(20)
            .foregroundStyle(palette.textPrimary)
            .presentationDetents([.height(300), .large])
        }
        .interactiveDismissDisabled(phase == .reading)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.bgCard.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LinearGradient.diagonal, lineWidth: 1).opacity(0.6))
    }

    @MainActor
    private func scan(_ url: URL) async {
        guard !running, phase != .reading else { return }
        guard let owner = session.authenticatedScope, let company = owner.companyID,
              Int(company).map({ $0 > 0 }) == true else {
            phase = .failed("Check your company account before you upload a file.")
            return
        }
        running = true
        phase = .reading
        fileName = url.lastPathComponent
        fileSize = 0
        defer { running = false; askLeave = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let types = ["pdf":"application/pdf", "png":"image/png", "jpg":"image/jpeg",
                     "jpeg":"image/jpeg", "heic":"image/heic"]
        guard let mime = types[url.pathExtension.lowercased()] else {
            phase = .failed("Select a PDF, PNG, JPEG or HEIC file.")
            return
        }
        let limit = 20 * 1024 * 1024
        let bytes = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            return try? file.read(upToCount: limit + 1)
        }.value
        guard session.authenticatedScope == owner else { return }
        guard let bytes, !bytes.isEmpty else {
            phase = .failed("The file did not open. Select a file with data.")
            return
        }
        fileSize = bytes.count
        guard bytes.count <= limit else {
            phase = .failed("Select a file of 20 MB or less.")
            return
        }
        do {
            let up = try await EusoTripAPI.shared.documentManagement.uploadDocument(
                name: url.lastPathComponent, type: "other", mimeType: mime, size: bytes.count,
                fileData: bytes.base64EncodedString(), entityType: "company", entityId: company)
            guard session.authenticatedScope == owner else { return }
            guard let number = Int(up.id), number > 0, String(number) == up.id,
                  up.name == url.lastPathComponent else { throw URLError(.badServerResponse) }
            let read = try? await EusoTripAPI.shared.documentManagement.classifyDocument(documentId: up.id)
            guard session.authenticatedScope == owner else { return }
            phase = .saved(read?.confirmedType(for: up.id))
        } catch {
            phase = .failed("Upload status is unknown. Check the document list before you scan this file again.")
        }
        askLeave = false
        if session.authenticatedScope == owner { await completed() }
    }
}
