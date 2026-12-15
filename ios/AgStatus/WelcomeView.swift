import SwiftUI
import UIKit

/// First-run screen: create a board, scan a setup QR, or paste a board URL.
struct WelcomeView: View {
    @Environment(SessionStore.self) private var store

    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 40
    @FocusState private var editingServer: Bool
    @State private var isCreating = false
    @State private var errorText: String?
    @State private var showScanner = false
    @State private var showURLEntry = false
    @State private var showServerField = false
    @State private var serverText = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                    .padding(.top, 40)
                creation
                existingBoard
                demoButton
            }
            .disabled(isCreating)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 410)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(isPresented: $showScanner) { ScannerView() }
        .sheet(isPresented: $showURLEntry) { BoardURLEntrySheet() }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(spacing: 12) {
            // The brand mark on the app icon's ground: Assets.xcassets' BrandMark (the
            // icon's mark alone, a vector PDF) and BrandGround, both written from the
            // icon artwork. 36 pt is the span of the ink of the SF Symbol this replaced
            // (waveform.path.ecg at 36 pt medium, about 35 by 37 pt). The symbols are
            // the asset catalog's generated ones, so a missing asset fails the build.
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.brandGround))
                    .frame(width: 84, height: 84)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Theme.cardBorder)
                    )
                Image(.brandMark)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 36, height: 36)
            }
            .accessibilityHidden(true)
            Text("AgStatus")
                .font(.system(size: titleSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(Theme.textPrimary)
            Text("See what your coding agents are doing and when they need you.")
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: 310)
        }
    }

    private var creation: some View {
        VStack(spacing: 12) {
            Button(action: createBoard) {
                HStack(spacing: 10) {
                    if isCreating {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(isCreating ? "Creating…" : "Create a new board")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accentFill)
            Text("Next, you’ll pair your computer.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            selfHosting

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(Theme.color(for: .blocked))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    private var existingBoard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
                Text("Already have a board?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(Theme.cardBorder).frame(height: 1)
            }
            .padding(.bottom, 12)

            Button {
                errorText = nil
                showScanner = true
            } label: {
                Label("Scan setup QR code", systemImage: "qrcode.viewfinder")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .tint(Theme.textPrimary)

            Button {
                errorText = nil
                showURLEntry = true
            } label: {
                Label("Paste board link", systemImage: "link")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .tint(Theme.textPrimary)
        }
    }

    private var selfHosting: some View {
        VStack(spacing: 10) {
            Button {
                withMotion(.snappy) { showServerField.toggle() }
                editingServer = showServerField
            } label: {
                HStack(spacing: 5) {
                    Text(serverChoice)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(showServerField ? .degrees(180) : .zero)
                }
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(showServerField ? "Expanded" : "Collapsed")

            if showServerField {
                TextField("https://your-server.example", text: $serverText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.subheadline, design: .monospaced))
                    .multilineTextAlignment(.leading)
                    .focused($editingServer)
                    .submitLabel(.done)
                    .onSubmit { editingServer = false }
                    .onChange(of: serverText) { errorText = nil }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.cardBorder)
                    )
                    .accessibilityLabel("Custom server URL")

                Text("Only new boards use this server. Clear the address to use the default server.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    // The value survives collapsing the field. Always show the normalized
    // destination when an override is active, including a non-default port.
    private var serverChoice: String {
        guard !serverText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Create on a different server"
        }
        guard let server = resolvedServerURL() else { return "Edit server address" }
        return "Create on \(server.absoluteString)"
    }

    private var demoButton: some View {
        Button("Explore a demo board") {
            store.startDemo()
        }
        .font(.body.weight(.semibold))
        .frame(minHeight: 44)
        .foregroundStyle(Theme.accent)
    }

    // MARK: - Actions

    private func createBoard() {
        guard !isCreating else { return }
        errorText = nil
        guard let base = resolvedServerURL() else {
            showServerField = true
            editingServer = true
            errorText = "Check the server address, for example https://status.example.com."
            return
        }
        editingServer = false
        isCreating = true
        Task {
            do {
                // Legacy single-tenant servers have no workspaces — the whole
                // server IS the board. Probe first so a self-hoster isn't met
                // with a misleading "board no longer exists" from the 404.
                if try await AgStatusAPI.serverMode(of: base) == .legacy {
                    let board = Board(baseURL: base, token: nil)
                    try await AgStatusAPI.validate(board)
                    store.adopt(board)
                } else {
                    let board = try await AgStatusAPI.createBoard(on: base)
                    store.adopt(board)
                }
            } catch {
                errorText = error.localizedDescription
            }
            isCreating = false
        }
    }

    /// The custom server field (when filled) wins; otherwise the default server.
    private func resolvedServerURL() -> URL? {
        let trimmed = serverText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Board.defaultServer }
        var candidate = trimmed
        let lowered = candidate.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            candidate = "https://" + candidate
        }
        // The rebuilt origin, not the URL as typed: on a legacy server this
        // value becomes the Board's baseURL as it stands, and normalizedOrigin
        // is the one place a baseURL may come from (API.swift says why).
        // Android's server field has always kept only the origin, too.
        guard let url = URL(string: candidate) else { return nil }
        return AgStatusAPI.normalizedOrigin(url)
    }
}

private struct BoardURLEntrySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BoardLinkForm()
                .navigationTitle("Paste board link")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// The link entry sheet and the camera fallback use the same URL rules,
/// validation and keyboard layout.
struct BoardLinkForm: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var cameraUnavailable = false
    @State private var text = ""
    @State private var errorText: String?
    @State private var pending: Board?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if cameraUnavailable {
                    Label("Camera scanning is unavailable", systemImage: "camera.slash")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                Text("Paste the board link from your dashboard or the setup output on your computer.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Board URL")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityHidden(true)
                    linkField
                }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(Theme.color(for: .blocked))
                }

                Button(action: connect) {
                    HStack(spacing: 10) {
                        if pending != nil { ProgressView().tint(.white) }
                        Text(pending == nil ? "Connect" : "Checking…")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentFill)
                .disabled(pending != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { fieldFocused = !cameraUnavailable }
        .task(id: pending) {
            guard let board = pending else { return }
            do {
                try await AgStatusAPI.validate(board)
                guard !Task.isCancelled else { return }
                store.adopt(board)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                pending = nil
                errorText = error.localizedDescription
            }
        }
    }

    private var linkField: some View {
        HStack(spacing: 8) {
            TextField("https://…/w/ags_…", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(.subheadline, design: .monospaced))
                .accessibilityLabel("Board URL")
                .focused($fieldFocused)
                .submitLabel(.go)
                .onSubmit(connect)
                .onChange(of: text) { errorText = nil }

            Button {
                if let pasted = UIPasteboard.general.string {
                    text = pasted
                    errorText = nil
                } else {
                    errorText = "Copy your board link first, or enter it here."
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Paste board URL")
        }
        .disabled(pending != nil)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardBorder))
    }

    private func connect() {
        guard pending == nil else { return }
        fieldFocused = false
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        let candidate = lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
            ? trimmed : "https://" + trimmed
        guard !trimmed.isEmpty, let url = URL(string: candidate),
              let board = AgStatusAPI.parseBoardURL(url) else {
            errorText = "Check the full board URL. A board link looks like https://agstatus.online/w/ags_…"
            return
        }
        errorText = nil
        pending = board
    }
}
