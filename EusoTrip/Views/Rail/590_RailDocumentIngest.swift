//
//  590_RailDocumentIngest.swift
//  EusoTrip — Rail 590 · Document Ingest (ESANG AI)
//

import SwiftUI

// MARK: - Outer shell

struct RailDocumentIngestScreen: View {
    @EnvironmentObject private var session: EusoTripSession
    let theme: Theme.Palette
    let documentId: String

    var body: some View {
        Shell(theme: theme) {
            RailDocumentIngestBody(documentId: documentId)
                .id(session.authenticatedScope)
        } nav: {
            BottomNav(
                leading: [NavSlot(label: "Home",      systemImage: "house",       isCurrent: false),
                          NavSlot(label: "Shipments", systemImage: "shippingbox", isCurrent: true)],
                trailing: [NavSlot(label: "Compliance", systemImage: "checkmark.shield", isCurrent: false),
                           NavSlot(label: "Me",          systemImage: "person",          isCurrent: false)],
                orbState: .idle
            )
        }
    }
}

// MARK: - Data shapes

private struct AnyCodable: Decodable {
    let value: Any

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else {
            value = NSNull()
        }
    }

    var displayValue: String {
        switch value {
        case let string as String: return string
        case let int as Int: return String(int)
        case let double as Double: return String(format: "%g", double)
        case let bool as Bool: return bool ? "Yes" : "No"
        default: return ""
        }
    }

}

private struct DocDashboard590: Decodable {
    let totalDocuments: Int?
    let pendingReview: Int?
    let expiringSoon: Int?
    let expired: Int?
    let recentUploads: [[String: AnyCodable]]?
    let byCategory: [[String: AnyCodable]]?
    let byType: [[String: AnyCodable]]?
    let byStatus: [[String: AnyCodable]]?
    let activeWorkflows: Int?
    let pendingSignatures: Int?
    let templatesAvailable: Int?

    // Backward-compat computed properties for the view
    var docsToday: Int? { totalDocuments }
    var docsStatusLabel: String? {
        if let pending = pendingReview, pending > 0 {
            return "\(pending) pending review"
        }
        return nil
    }
}

private struct DocIdIn590: Encodable { let documentId: String }

private struct DocumentExtractionWire590: Decodable {
    struct Classification: Decodable {
        let type: String
        let confidence: Double
    }

    let documentId: String
    let success: Bool
    let status: String
    let extractedData: [String: AnyCodable]?
    let fieldsExtracted: Int
    let confidence: Double
    let classification: Classification
    let regulatedFields: [String]
    let grounded: Bool
    let requiresHumanConfirmation: Bool
    let warnings: [String]
    let error: String?
}

// MARK: - Body

private struct RailDocumentIngestBody: View {
    @Environment(\.palette) private var palette
    let documentId: String

    @EnvironmentObject private var session: EusoTripSession
    @Environment(\.dismiss) private var dismiss
    @State private var selected: DocumentManagementAPI.Document?
    @State private var choices: [DocumentManagementAPI.Document] = []
    @State private var reading = false
    private var activeID: String? {
        let value = selected?.id ?? documentId
        guard let n = Int(value), n > 0, String(n) == value else { return nil }
        return value
    }
    @State private var extraction: DocumentExtractionWire590? = nil
    @State private var dashboard: DocDashboard590? = nil
    @State private var isCreating = false
    @State private var loadError: String? = nil
    @State private var actionMessage: String? = nil

    // MARK: Derived

    private var confidencePct: Double { min(max((extraction?.confidence ?? 0) * 100, 0), 100) }
    private var confidenceLabel: String { !parseStatusOk ? "—" : "\(Int(confidencePct.rounded()))%" }
    private var parseStatusLabel: String {
        if reading { return "READING" }
        switch extraction?.status.lowercased() {
        case "read": return "READ"
        case "pending": return "READING"
        case "nothing_read": return "NOTHING READ"
        case "unreadable_type": return "UNREADABLE TYPE"
        case "scanner_unavailable": return "SCANNER OFFLINE"
        default: return "NOT READ"
        }
    }
    private var parseStatusOk: Bool {
        extraction?.status.lowercased() == "read" && extraction?.success == true
    }
    private var docTypeLabel: String {
        switch extraction?.classification.type.lowercased() {
        case "bill_of_lading": return "BILL OF LADING"
        case "booking":        return "BOOKING"
        case "rail_waybill", "waybill": return "RAIL WAYBILL"
        case let value?: return (value.replacingOccurrences(of: "_", with: " ")).uppercased()
        default: return "UNCLASSIFIED DOCUMENT"
        }
    }
    private var fieldsNormalized: Int { extraction?.fieldsExtracted ?? 0 }
    private var documentCount: String { dashboard?.totalDocuments.map(String.init) ?? "—" }
    private var docsStatusLabel: String { dashboard?.docsStatusLabel ?? "-" }
    private var regulatedCount: Int { extraction?.regulatedFields.count ?? 0 }
    private var extractedRows: [(String, String)] {
        (extraction?.extractedData ?? [:])
            .compactMap { key, value in
                let rendered = value.displayValue.trimmingCharacters(in: .whitespacesAndNewlines)
                return rendered.isEmpty ? nil : (key, rendered)
            }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    // MARK: View

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.s3) {
                eyebrow
                titleRow
                IridescentHairline()
                heroParseCard
                extractedFieldsCard
                if let loadError { statusBanner(loadError, color: Brand.danger) }
                if let actionMessage { statusBanner(actionMessage, color: Brand.success) }
                kpiStrip
                ctaPair
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, Space.s4)
            .padding(.top, Space.s3)
        }
        .task(id: activeID) { await loadAll() }
        .refreshable { await loadAll() }
    }

    // MARK: Eyebrow

    private var eyebrow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("RAIL ENGINEER · DOC INTAKE")
                .font(.system(size: 11, weight: .bold))
                .kerning(1.0)
                .foregroundStyle(LinearGradient.primary)
            Spacer()
            Text("ESANG AI")
                .font(.system(size: 9, weight: .heavy).monospaced())
                .kerning(0.6)
                .foregroundColor(palette.textTertiary)
        }
    }

    // MARK: Title row (back button + title + right meta)

    private var titleRow: some View {
        HStack(alignment: .top, spacing: Space.s3) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    .background(Circle().fill(palette.bgCard))
            }
            .accessibilityLabel("Back")

            VStack(alignment: .leading, spacing: 2) {
                Text("Document Ingest")
                    .font(.system(size: 22, weight: .bold))
                    .kerning(-0.3)
                    .foregroundColor(palette.textPrimary)
                Text("Extracted values · Review required")
                    .font(.system(size: 11).monospaced())
                    .kerning(0.4)
                    .foregroundColor(palette.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(docTypeLabel)
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(palette.textTertiary)
                Text(parseStatusLabel)
                    .font(.system(size: 11).monospaced())
                    .kerning(0.4)
                    .foregroundColor(palette.textSecondary)
            }
        }
    }

    // MARK: Hero parse card

    private var heroParseCard: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack {
                Menu {
                    ForEach(choices) { item in
                        Button(item.name) {
                            extraction = nil
                            actionMessage = nil
                            selected = item
                        }
                    }
                } label: {
                    Label(selected?.name ?? activeID.map { "Document " + $0 } ?? "Select a document", systemImage: "doc.text")
                }
                .disabled(reading || isCreating || choices.isEmpty)
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(palette.textTertiary)
                Spacer()
                Text("PROPOSAL")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(palette.textTertiary)
            }

            HStack(alignment: .lastTextBaseline, spacing: Space.s2) {
                Text(confidenceLabel)
                    .font(.system(size: 34, weight: .semibold))
                    .kerning(-0.3)
                    .foregroundStyle(LinearGradient.diagonal)
                Text("confidence")
                    .font(.system(size: 13, weight: .medium))
                    .kerning(0.4)
                    .foregroundColor(palette.textSecondary)
                Spacer()
                Text(parseStatusLabel)
                    .font(.system(size: 20, weight: .semibold).monospaced())
                    .kerning(0.2)
                    .foregroundColor(parseStatusOk ? Brand.success : (extraction == nil ? palette.textSecondary : Brand.warning))
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.black.opacity(0.08))
                        .frame(height: 6)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient.diagonal)
                        .frame(width: parseStatusOk ? geo.size.width * confidencePct / 100 : 0, height: 6)
                }
            }
            .frame(height: 6)

            Text(extraction == nil ? "Field count unavailable" : "\(fieldsNormalized) field\(fieldsNormalized == 1 ? "" : "s") detected in the stored document")
                .font(.system(size: 11, weight: .medium))
                .kerning(0.2)
                .foregroundColor(palette.textPrimary)

            Text(extraction == nil ? "Source unavailable" : extraction?.grounded == true
                 ? "Location in document recorded · Confirmation required"
                 : "No location in document recorded · Confirmation required")
                .font(.system(size: 9).monospaced())
                .kerning(0.3)
                .foregroundColor(palette.textTertiary)
        }
        .padding(Space.s4)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(palette.bgCard)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(LinearGradient.diagonal, lineWidth: 1)
                        .opacity(0.22)
                )
        )
    }

    // MARK: Extracted fields card

    private var extractedFieldsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("EXTRACTED FIELDS · REVIEW REQUIRED")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(palette.textTertiary)
                Spacer()
                Text(extraction == nil ? "—" : "\(fieldsNormalized)")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.6)
                    .foregroundColor(palette.textTertiary)
            }
            .padding(.bottom, Space.s3)

            if extractedRows.isEmpty {
                Text(activeID == nil ? "Select a document to review its values." : (reading ? "Reading document…" : "No values are available for review."))
                    .font(.system(size: 11))
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
            } else {
                ForEach(Array(extractedRows.enumerated()), id: \.offset) { index, row in
                    fieldRow(
                        label: row.0.replacingOccurrences(of: "_", with: " "),
                        value: row.1,
                        mono: true,
                        isLast: index == extractedRows.count - 1
                    )
                }
            }
        }
        .padding(Space.s4)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(palette.bgCard)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func fieldRow(label: String, value: String, mono: Bool, isLast: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundColor(palette.textTertiary)
                Spacer()
                Group {
                    if mono {
                        Text(value)
                            .font(.system(size: 11, weight: .bold).monospaced())
                    } else {
                        Text(value)
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .foregroundColor(palette.textPrimary)
            }
            .padding(.vertical, 10)
            if !isLast {
                Divider().overlay(Color.black.opacity(0.06))
            }
        }
    }

    // MARK: KPI strip (custom — first tile is gradient)

    private var kpiStrip: some View {
        HStack(spacing: Space.s2) {
            // Gradient tile
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(LinearGradient.diagonal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DOCUMENTS")
                        .font(.system(size: 11, weight: .bold))
                        .kerning(0.6)
                        .foregroundColor(.white.opacity(0.85))
                    Text(documentCount)
                        .font(.system(size: 18, weight: .semibold).monospacedDigit())
                        .foregroundColor(palette.textPrimary)
                    Text(docsStatusLabel)
                        .font(.system(size: 9).monospaced())
                        .kerning(0.4)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 66)

            MetricTile(label: "FIELDS",  value: extraction == nil ? "—" : "\(fieldsNormalized)")
            MetricTile(label: "REGULATED", value: extraction == nil ? "—" : "\(regulatedCount)",
                       accent: extraction == nil ? palette.textTertiary : (regulatedCount > 0 ? Brand.warning : Brand.success))
        }
    }

    // MARK: CTA pair

    private var rawDocumentLines: [String] {
        guard extraction != nil else { return ["No scan result is available."] }
        var lines = [
            "Document: \(activeID ?? "Select a document")",
            "Type proposal: \(docTypeLabel)",
            "Status: \(parseStatusLabel)",
            "Confidence: \(confidenceLabel)",
            "Grounded: \(extraction?.grounded == true ? "yes" : "no")",
            "Human confirmation required: \(extraction?.requiresHumanConfirmation == true ? "yes" : "no")",
        ]
        lines.append(contentsOf: extractedRows.map { "\($0.0): \($0.1)" })
        lines.append(contentsOf: (extraction?.warnings ?? []).map { "Warning: \($0)" })
        return lines
    }

    private var ctaPair: some View {
        HStack(spacing: Space.s3) {
            Button(action: { isCreating = true; Task { await rereadStoredDocument() } }) {
                HStack {
                    if isCreating {
                        ProgressView().tint(palette.textPrimary).scaleEffect(0.8)
                    }
                    Text("Re-read stored document")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LinearGradient.diagonal, lineWidth: 1.5))
            }
            .disabled(isCreating || reading || activeID == nil)

            RailSecondaryActionButton(
                title: "Raw doc",
                sheetTitle: "Raw document extraction",
                lines: rawDocumentLines,
                fillWidth: true,
                systemImage: "doc.viewfinder"
            )
        }
    }

    // MARK: Data loading

    @MainActor
    private func loadAll() async {
        guard !reading, !isCreating, let owner = session.authenticatedScope else { return }
        reading = true
        defer { reading = false }
        loadError = nil
        actionMessage = nil
        let api = EusoTripAPI.shared
        do {
            let list = try await api.documentManagement.getDocuments(page: 1, pageSize: 100)
            guard session.authenticatedScope == owner, !Task.isCancelled else { return }
            choices = list.documents
            if let id = activeID {
                try await readProposal(id, owner: owner)
            } else if choices.isEmpty {
                loadError = "No documents are available."
            }
        } catch {
            extraction = nil
            loadError = "The documents did not load. Refresh the list."
        }
        guard session.authenticatedScope == owner, !Task.isCancelled else { return }
        dashboard = try? await api.queryNoInput("documentManagement.getDocumentDashboard")
    }

    @MainActor
    private func readProposal(_ id: String, owner: EusoTripSession.AuthenticatedScope) async throws {
        let value: DocumentExtractionWire590 = try await EusoTripAPI.shared.mutation(
            "documentManagement.extractDocumentData", input: DocIdIn590(documentId: id))
        guard session.authenticatedScope == owner, activeID == id, !Task.isCancelled,
              value.documentId == id, value.requiresHumanConfirmation,
              value.success == (value.status == "read"), (0...1).contains(value.confidence)
        else { throw URLError(.badServerResponse) }
        extraction = value
    }

    @MainActor
    private func rereadStoredDocument() async {
        defer { isCreating = false }
        guard let id = activeID, let owner = session.authenticatedScope else { return }
        loadError = nil
        actionMessage = nil
        extraction = nil
        do {
            let result = try await EusoTripAPI.shared.documentManagement.classifyDocument(documentId: id)
            guard result.documentId == id, session.authenticatedScope == owner else { return }
            try await readProposal(id, owner: owner)
            if parseStatusOk {
                actionMessage = "Review every proposed value before filing."
            }
        } catch {
            loadError = "The scan result is unavailable. Refresh the document."
        }
    }

    private func statusBanner(_ message: String, color: Color) -> some View {
        Text(message)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.10))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.35), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
