import SwiftUI

/// The iPhone remote: pick a camera, connect, see live view, take photos or video, change settings.
struct RemoteView: View {
    @Bindable var session: RemoteSession
    @State private var showLog = false

    var body: some View {
        List {
            Section {
                Picker("Camera", selection: Binding(
                    get: { session.camera },
                    set: { newValue in Task { await session.perform(.selectCamera(newValue)) } }
                )) {
                    ForEach(RemoteCameraID.allCases) { camera in
                        Text(camera.shortName).tag(camera)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(session.connection == .connecting)

                connectionRow
                Text(RemoteHelp.howToConnect(session.camera))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if session.connection == .connected {
                if session.capabilities.contains(.liveView) {
                    Section("Live view") {
                        liveView
                        Toggle("Show live view", isOn: $session.wantsLiveView)
                    }
                }

                Section {
                    controls
                    if let error = session.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if session.capabilities.contains(.settings) {
                    settingsSection
                }

                let missing = RemoteHelp.missingFeatures(session.capabilities)
                if !missing.isEmpty {
                    Section {
                        Text("Not available for this camera: \(missing).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                DisclosureGroup("Connection log", isExpanded: $showLog) {
                    if session.log.isEmpty {
                        Text("Nothing yet.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(session.log.enumerated().reversed()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    if !session.log.isEmpty {
                        Button("Clear log") { session.clearLog() }
                    }
                }
            }
        }
        .navigationTitle("Remote")
        .onChange(of: session.connection) { _, state in
            // Keep the screen on while driving the camera.
            UIApplication.shared.isIdleTimerDisabled = (state == .connected)
        }
    }

    @ViewBuilder
    private var connectionRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.statusText)
                    .font(.subheadline)
                if let battery = session.batteryPercent {
                    Text("Camera battery \(battery)%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            switch session.connection {
            case .connecting:
                ProgressView()
            case .connected:
                Button("Disconnect", role: .destructive) {
                    Task { await session.perform(.disconnect) }
                }
                .buttonStyle(.bordered)
            case .disconnected, .failed:
                Button("Connect") {
                    Task { await session.perform(.connect) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var liveView: some View {
        ZStack {
            Rectangle().fill(.black)
            if let image = session.liveImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(session.wantsLiveView ? "Waiting for live view..." : "Live view off")
                    .foregroundStyle(.white.opacity(0.7))
                    .font(.footnote)
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .overlay {
            if session.capabilities.contains(.touchFocus) {
                GeometryReader { proxy in
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { value in
                            let point = CGPoint(x: value.location.x / max(proxy.size.width, 1),
                                                y: value.location.y / max(proxy.size.height, 1))
                            Task { await session.focus(at: point) }
                        })
                }
            }
        }
        .listRowInsets(EdgeInsets())
        .accessibilityLabel("Live view. Tap to focus.")
    }

    private var controls: some View {
        HStack(spacing: 24) {
            Spacer()
            if session.capabilities.contains(.halfPress) {
                FocusHoldButton { pressed in
                    Task { await session.perform(.halfPress(pressed)) }
                }
            }
            Button {
                Task { await session.perform(.takePicture) }
            } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 68, height: 68)
                    Circle().stroke(.gray, lineWidth: 3).frame(width: 76, height: 76)
                }
            }
            .buttonStyle(.plain)
            .disabled(session.isBusy || !session.capabilities.contains(.shutter))
            .accessibilityLabel("Take picture")

            if session.capabilities.contains(.video) {
                Button {
                    Task { await session.perform(.toggleRecording) }
                } label: {
                    Image(systemName: session.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 44))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
                .accessibilityLabel(session.isRecording ? "Stop recording" : "Start recording")
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .overlay(alignment: .topTrailing) {
            if session.isBusy { ProgressView() }
        }
    }

    private var settingsSection: some View {
        Section {
            if session.settings.isEmpty {
                Text("No settings read yet.").foregroundStyle(.secondary)
            }
            ForEach(session.settings) { setting in
                SettingRow(setting: setting) { value in
                    Task { await session.perform(.setSetting(setting.kind, value)) }
                } step: { steps in
                    Task { await session.perform(.stepSetting(setting.kind, steps)) }
                }
            }
        } header: {
            HStack {
                Text("Settings")
                Spacer()
                Button("Refresh") {
                    Task { await session.perform(.refreshSettings) }
                }
                .font(.caption)
            }
        }
    }
}

private struct SettingRow: View {
    let setting: RemoteSetting
    let choose: (String) -> Void
    let step: (Int) -> Void

    var body: some View {
        HStack {
            Text(setting.kind.title)
            Spacer()
            if setting.isWritable && !setting.options.isEmpty {
                Button { step(-1) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .disabled(setting.stepped(by: -1) == nil)
                Menu {
                    ForEach(setting.options, id: \.self) { option in
                        Button {
                            choose(option)
                        } label: {
                            if option == setting.value {
                                Label(option, systemImage: "checkmark")
                            } else {
                                Text(option)
                            }
                        }
                    }
                } label: {
                    Text(setting.value).monospacedDigit().frame(minWidth: 60)
                }
                Button { step(1) } label: { Image(systemName: "plus.circle") }
                    .buttonStyle(.borderless)
                    .disabled(setting.stepped(by: 1) == nil)
            } else {
                Text(setting.value)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Press and hold to focus (half-press), release to let go.
private struct FocusHoldButton: View {
    let onChange: (Bool) -> Void
    @GestureState private var isPressed = false

    var body: some View {
        Text("AF")
            .font(.headline)
            .frame(width: 52, height: 52)
            .background(Circle().fill(isPressed ? Color.green.opacity(0.6) : Color.secondary.opacity(0.2)))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { _, state, _ in state = true }
            )
            .onChange(of: isPressed) { _, pressed in onChange(pressed) }
            .accessibilityLabel("Hold to focus")
    }
}

enum RemoteHelp {
    static func howToConnect(_ camera: RemoteCameraID) -> String {
        switch camera {
        case .sony:
            return "A7CR (Bluetooth): MENU > Network > Bluetooth > Bluetooth Function On, Bluetooth Rmt Ctrl On, then Pairing. Tap Connect and accept the pairing request on the iPhone and the camera. Live view and settings are not available for the Sony yet."
        case .olympus:
            return "OM-3: start the camera's smartphone Wi-Fi connection, join its network in Settings > Wi-Fi, then tap Connect. The camera switches to shooting mode; Disconnect switches it back for transfers. Not yet confirmed on the OM-3."
        case .ricoh:
            return "GR IV: join the camera's Wi-Fi first (the GR IV tab can wake it over Bluetooth), then tap Connect. Aperture and shutter follow the camera's mode dial. Video and touch focus are experimental."
        }
    }

    static func missingFeatures(_ capabilities: RemoteCapabilities) -> String {
        var names: [String] = []
        if !capabilities.contains(.liveView) { names.append("live view") }
        if !capabilities.contains(.video) { names.append("video") }
        if !capabilities.contains(.settings) { names.append("settings") }
        if !capabilities.contains(.halfPress) { names.append("half-press focus") }
        if !capabilities.contains(.touchFocus) { names.append("touch focus") }
        return names.joined(separator: ", ")
    }
}
