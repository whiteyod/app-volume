import SwiftUI

@main
struct AppVolumeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = VolumeModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.shutdown()
                }
        } label: {
            Image(systemName: "slider.vertical.3")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MenuView: View {
    @EnvironmentObject var model: VolumeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "hifispeaker.fill").frame(width: 22)
                Text(model.outputName).font(.headline).lineLimit(1)
                Spacer()
            }
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(model.outputVolume) },
                                      set: { model.setOutputVolume(Float($0)) }), in: 0...1)
                Text("\(Int((model.outputVolume * 100).rounded()))%")
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
            }

            Divider()

            if model.apps.isEmpty {
                Text("No apps are playing audio")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.apps) { app in
                    AppRow(app: app)
                }
            }

            Divider()

            HStack {
                Button("Reset all") { model.resetAll() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 320)
    }
}

struct AppRow: View {
    @EnvironmentObject var model: VolumeModel
    let app: AppEntry

    var body: some View {
        let muted = model.isMuted(app.id)
        let volume = model.volume(for: app.id)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Group {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: "app.dashed").resizable()
                    }
                }
                .frame(width: 22, height: 22)
                .opacity(app.isPlaying ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 0) {
                    Text(app.name).lineLimit(1).font(.system(size: 12, weight: .medium))
                    HStack(spacing: 6) {
                        Button {
                            model.toggleMute(app.id)
                        } label: {
                            Image(systemName: muted ? "speaker.slash.fill" : speakerIcon(volume))
                                .frame(width: 16)
                                .foregroundStyle(muted ? Color.red : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(muted ? "Unmute" : "Mute")

                        Slider(value: Binding(get: { Double(volume) },
                                              set: { model.setVolume(Float($0), for: app.id) }), in: 0...1)
                            .controlSize(.small)
                            .disabled(muted)
                        Text(muted ? "Muted" : "\(Int((volume * 100).rounded()))%")
                            .monospacedDigit().font(.system(size: 11)).foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
            if let error = model.errors[app.id] {
                Text(error).font(.caption2).foregroundStyle(.red).padding(.leading, 30)
            }
        }
    }

    private func speakerIcon(_ v: Float) -> String {
        switch v {
        case ..<0.01: return "speaker.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}
