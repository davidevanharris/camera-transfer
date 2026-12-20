import SwiftUI

/// Pause, Resume, End import (asks first) and the camera remote's shutter. Says plainly what the watch
/// cannot do. Controls work only while the iPhone app answers; a command is never kept for later.
struct ControlsPage: View {
    @Environment(WatchStore.self) private var store
    @State private var confirmEnd = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
    }

    private static func presentation(status: WatchStatus?, job: WatchJob?, now: Date) -> WatchJobPresentation? {
        guard let status, let job else { return nil }
        return WatchWording.present(job: job, age: status.age(at: now), phoneInBackground: status.phoneInBackground)
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let status = store.status
        let job = status?.primaryJob(at: now)
        let presentation = Self.presentation(status: status, job: job, now: now)
        let usable = store.isReachable && presentation?.freshness != .lost && store.pending == nil
        let jobCommands = (job?.allowed ?? []).filter { $0 != .pressShutter }
        ScrollView {
            VStack(spacing: 8) {
                if job == nil {
                    Text(WatchWording.idleSentence)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if jobCommands.isEmpty {
                    Text(WatchWording.noControlsForJob)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                ForEach(jobCommands, id: \.self) { command in
                    Button {
                        if command.needsConfirmation { confirmEnd = true } else { store.send(command, job: job) }
                    } label: {
                        Label(command.title, systemImage: command.symbolName)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!usable)
                }
                if status?.remoteReady == true {
                    Button {
                        store.send(.pressShutter, job: nil)
                    } label: {
                        Label(WatchCommand.pressShutter.title, systemImage: WatchCommand.pressShutter.symbolName)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!store.isReachable || store.pending != nil)
                }
                if let banner = store.banner {
                    Text(banner).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                } else if !store.isReachable && (job != nil || status?.remoteReady == true) {
                    Text(WatchWording.notReachable).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Text(WatchWording.limits)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog(WatchWording.endTitle, isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End import") { store.send(.stop, job: job) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(WatchWording.endMessage(added: job?.addedCount, left: job?.leftCount, source: job?.sourceName))
        }
    }
}
