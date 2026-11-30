import SwiftUI

struct WatchRemoteView: View {
    @Bindable var model: WatchRemoteModel

    var body: some View {
        TabView {
            ShutterPage(model: model)
            if model.snapshot.capabilities.contains(.settings) && !model.snapshot.settings.isEmpty {
                SettingsPage(model: model)
            }
            CameraPage(model: model)
        }
        .tabViewStyle(.verticalPage)
        .onAppear { model.onAppear() }
        .onDisappear { model.onDisappear() }
    }
}

private struct ShutterPage: View {
    @Bindable var model: WatchRemoteModel

    private var snapshot: RemoteSnapshot { model.snapshot }
    private var connected: Bool { snapshot.connection == .connected }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.black)
                if let preview = model.preview, connected, snapshot.capabilities.contains(.liveView) {
                    Image(uiImage: preview).resizable().scaledToFit()
                } else {
                    Text(statusLine)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
            }
            .frame(maxHeight: 90)

            if connected {
                HStack(spacing: 10) {
                    Button {
                        model.send(.takePicture)
                    } label: {
                        Image(systemName: "camera.fill").font(.title3)
                    }
                    .tint(.white)
                    .disabled(snapshot.isBusy || !snapshot.capabilities.contains(.shutter))
                    .accessibilityLabel("Take picture")

                    if snapshot.capabilities.contains(.video) {
                        Button {
                            model.send(.toggleRecording)
                        } label: {
                            Image(systemName: snapshot.isRecording ? "stop.fill" : "record.circle")
                                .font(.title3)
                        }
                        .tint(.red)
                        .disabled(snapshot.isBusy)
                        .accessibilityLabel(snapshot.isRecording ? "Stop recording" : "Start recording")
                    }
                }
            } else {
                Button(snapshot.connection == .connecting ? "Connecting..." : "Connect \(snapshot.camera.shortName)") {
                    model.send(.connect)
                }
                .disabled(snapshot.connection == .connecting)
            }

            if let error = model.lastError {
                Text(error).font(.caption2).foregroundStyle(.orange).lineLimit(2)
            }
        }
        .padding(.horizontal, 2)
    }

    private var statusLine: String {
        if !model.phoneReachable { return "Open Camera Transfer on your iPhone" }
        return snapshot.statusText
    }
}

private struct SettingsPage: View {
    @Bindable var model: WatchRemoteModel

    var body: some View {
        List {
            ForEach(model.snapshot.settings) { setting in
                HStack(spacing: 4) {
                    VStack(alignment: .leading) {
                        Text(setting.kind.watchTitle).font(.caption2).foregroundStyle(.secondary)
                        Text(setting.value).font(.body.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    if setting.isWritable && !setting.options.isEmpty {
                        Button { model.send(.stepSetting(setting.kind, -1)) } label: { Image(systemName: "minus") }
                            .buttonStyle(.bordered)
                            .frame(width: 34)
                            .disabled(setting.stepped(by: -1) == nil)
                        Button { model.send(.stepSetting(setting.kind, 1)) } label: { Image(systemName: "plus") }
                            .buttonStyle(.bordered)
                            .frame(width: 34)
                            .disabled(setting.stepped(by: 1) == nil)
                    }
                }
            }
        }
    }
}

private struct CameraPage: View {
    @Bindable var model: WatchRemoteModel

    var body: some View {
        List {
            Section("Camera") {
                ForEach(RemoteCameraID.allCases) { camera in
                    Button {
                        model.send(.selectCamera(camera))
                    } label: {
                        HStack {
                            Text(camera.shortName)
                            Spacer()
                            if camera == model.snapshot.camera {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Section {
                Toggle("Preview", isOn: $model.previewEnabled)
                if model.snapshot.connection == .connected {
                    Button("Disconnect", role: .destructive) { model.send(.disconnect) }
                }
            }
            Section {
                Text(model.snapshot.statusText).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
