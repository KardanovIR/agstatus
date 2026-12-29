import SwiftUI
import UIKit

/// Shows a fresh pairing code, its countdown, and the one command to run.
struct PairSheet: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Platform {
        case unix, windows
    }

    private enum Phase {
        case loading
        case ready(PairCode, expiresAt: Date)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var copied = false
    @State private var platform = Platform.unix
    @State private var initialSessions: Set<String>?

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading:
                    loadingView
                case .ready(let code, let expiresAt):
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        codeContent(code: code, expiresAt: expiresAt, now: context.date)
                    }
                case .failed(let message):
                    ScrollView { failedView(message) }
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Pair your computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .task { await fetchCode() }
        .onChange(of: store.connection, initial: true) { _, connection in
            if connection == .live, initialSessions == nil {
                initialSessions = Set(store.sessions.map(\.id))
            }
        }
        .onChange(of: platform) { copied = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withMotion { copied = false }
        }
    }

    // MARK: - Phases

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Getting a fresh code…")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func codeContent(code: PairCode, expiresAt: Date, now: Date) -> some View {
        let remaining = Int(expiresAt.timeIntervalSince(now).rounded(.down))
        if remaining > 0 {
            activeCodeView(code: code, remaining: remaining)
        } else {
            ScrollView { expiredView }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func activeCodeView(code: PairCode, remaining: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 8) {
                    Text(code.code)
                        .font(.system(size: 44, weight: .bold, design: .monospaced))
                        .kerning(2)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .accessibilityLabel("Pairing code \(code.code)")
                    Label("Single use · Expires in \(Self.timeString(remaining))", systemImage: "clock")
                        .font(.subheadline.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(remaining < 60 ? Theme.color(for: .testing) : Theme.textSecondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                .frame(maxWidth: .infinity)

                if let board = store.board, store.connection != .boardGone {
                    instructions(for: board, code: code)
                    connectionFeedback
                    Button("Get a new code") {
                        Task { await fetchCode(forceNew: true) }
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityHint("Use a new code to pair another computer.")
                } else {
                    Text("This board is no longer available.")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: 500)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var platformPicker: some View {
        Picker("Computer", selection: $platform) {
            Text("macOS or Linux").tag(Platform.unix)
            Text("Windows").tag(Platform.windows)
        }
    }

    private func instructions(for board: Board, code: PairCode) -> some View {
        let command = platform == .windows ? code.powerShellCommand(for: board) : code.command(for: board)
        return VStack(alignment: .leading, spacing: 12) {
            Text("1. Run this on your computer")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if typeSize.isAccessibilitySize {
                platformPicker.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                platformPicker.pickerStyle(.segmented)
            }
            Text(platform == .windows
                 ? "Paste this command into PowerShell on the PC running your agents."
                 : "Paste this command into a terminal on the computer running your agents.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)

            Text(command)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardBorder))

            Button {
                copyCommand(command)
            } label: {
                Label(copied ? "Copied" : "Copy command", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accentFill)

            Text("2. Start a session")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            Text("When the installer confirms pairing, start a new Claude Code or Codex session. You’ll see it on this board when it reports activity.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            Text("The installer sets up Codex if it detects it. Trust the AgStatus hook in Settings → Hooks on Codex Desktop or use /hooks in the Codex CLI.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .foregroundStyle(Theme.textPrimary)
    }

    // Pair claims aren't part of the stream. Report only observed board
    // activity. Another computer may have started the new session.
    @ViewBuilder
    private var connectionFeedback: some View {
        switch store.connection {
        case .live:
            if let initialSessions, let session = store.sessions.first(where: { !initialSessions.contains($0.id) }) {
                Button { dismiss() } label: {
                    Label("View new session on board · \(session.name)", systemImage: "checkmark.circle")
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                }
                .foregroundStyle(Theme.accent)
            } else {
                Label("Board connected · Listening for sessions", systemImage: "checkmark.circle")
                    .foregroundStyle(Theme.accent)
            }
        case .connecting, .idle, .reconnecting:
            Label("Waiting for the board to reconnect", systemImage: "wifi.slash")
                .foregroundStyle(Theme.textSecondary)
        case .boardGone, .demo:
            EmptyView()
        }
    }

    private var expiredView: some View {
        VStack(spacing: 16) {
            Image(systemName: "clock.badge.xmark")
                .font(.system(size: 40))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            Text("Code expired")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Codes only live for a few minutes. Grab a new one.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await fetchCode(forceNew: true) }
            } label: {
                Label("New code", systemImage: "arrow.clockwise")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accentFill)
        }
        .padding(32)
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(Theme.color(for: .testing))
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await fetchCode() }
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accentFill)
        }
        .padding(32)
    }

    // MARK: - Actions

    @MainActor
    private func fetchCode(forceNew: Bool = false) async {
        phase = .loading
        copied = false
        do {
            let code = try await store.pairCode(forceNew: forceNew)
            if store.connection == .live {
                initialSessions = Set(store.sessions.map(\.id))
            }
            phase = .ready(
                code,
                expiresAt: Date().addingTimeInterval(TimeInterval(code.expiresInSeconds))
            )
        } catch APIError.rateLimited {
            phase = .failed("A few codes are already out for this board. Wait a minute for one to expire, then try again.")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func copyCommand(_ command: String) {
        UIPasteboard.general.string = command
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withMotion { copied = true }
        AccessibilityNotification.Announcement("Command copied").post()
    }

    private static func timeString(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

extension PairCode {
    /// The Windows installer accepts -Code and -Url. Keep the installer on
    /// the public origin even on a self-hosted board, as command(for:) does.
    /// PowerShell literal strings escape a single quote by doubling it.
    func powerShellCommand(for board: Board) -> String {
        func literal(_ word: String) -> String {
            "'" + word.replacingOccurrences(of: "'", with: "''") + "'"
        }
        let installer = Board.defaultServer.appendingPathComponent("install.ps1")
        var command = "& ([scriptblock]::Create((irm \(installer.absoluteString)))) -Code \(literal(code))"
        if !board.isDefaultServer {
            command += " -Url \(literal(board.baseURL.absoluteString))"
        }
        return command
    }
}
