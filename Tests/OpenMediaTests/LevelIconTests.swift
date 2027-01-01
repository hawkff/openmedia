@testable import OpenMedia
import OpenMediaCore
import SwiftUI
import Testing

struct LevelIconTests {
    private func icon(
        _ name: String, _ transport: AudioSnapshot.Transport = .bluetooth(modelUID: nil),
        volume: Double = 0.5, muted: Bool = false
    ) -> LevelIcon {
        .volume(AudioSnapshot(
            deviceID: 1, deviceName: name, transport: transport, channels: [.init(element: 0, value: volume)],
            canSetVolume: true, isMuted: muted, canSetMute: true
        ))
    }

    @Test func modelTakesPriorityOverBluetoothName() {
        #expect(icon("Beats", .bluetooth(modelUID: "200a 4c")) == .system("airpodsmax"))
        #expect(icon("Renamed", .bluetooth(modelUID: "004C 2024")) == .system("airpodspro"))
        #expect(icon("Renamed", .bluetooth(modelUID: "2013 4C")) == .system("airpods.gen3"))
        #expect(icon("AirPods", .bluetooth(modelUID: "201A 4C")) == .beats)
        #expect(icon("Speaker", .bluetooth(modelUID: "201A 1234")) == .bluetooth)
    }

    @Test func unknownModelsUseTheOutputName() {
        #expect(icon("Sam’s AirPods Pro", .bluetooth(modelUID: "unknown")) == .system("airpodspro"))
        #expect(icon("AIRPODS MAX") == .system("airpodsmax"))
        #expect(icon("AirPods") == .system("airpods"))
        #expect(icon("Beats Studio Pro") == .beats)
        #expect(icon("Powerbeats Pro") == .beats)
        #expect(icon("Kitchen speaker") == .bluetooth)
    }

    @Test func newerAirPodsUseAvailableSymbols() {
        let fourth = icon("Renamed", .bluetooth(modelUID: "201b 4c"))
        let pro = icon("Renamed", .bluetooth(modelUID: "2027 4c"))
        #expect(fourth == icon("AirPods 4"))
        #expect(pro == icon("AirPods Pro 3"))
        if #available(macOS 15.2, *) {
            #expect(fourth == .system("airpods.gen4"))
        } else {
            #expect(fourth == .system("airpods.gen3"))
        }
        if #available(macOS 27, *) {
            #expect(pro == .system("airpods.pro.gen3"))
        } else {
            #expect(pro == .system("airpodspro"))
        }
    }

    @Test func otherOutputsAndSilenceKeepSpeakerFeedback() {
        #expect(icon("AirPods", .other) == .system("speaker.wave.2.fill"))
        #expect(icon("AirPods", muted: true) == .system("speaker.slash.fill"))
        #expect(icon("Beats", volume: 0) == .system("speaker.slash.fill"))
        #expect(icon("Speaker", volume: .nan) == .system("speaker.fill"))
    }
}

extension RenderingTests {
    @Test func bluetoothVolumeIconsFitBesideTheCamera() async throws {
        let housing = try #require(CameraHousing(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        let models = ["2002 4c", "201b 4c", "2024 4c", "2027 4c", "200a 4c", "2017 4c", "unknown"]
        func row(_ model: String) -> some View {
            let route = AudioSnapshot.Transport.bluetooth(modelUID: model)
            var notch = sampleMeter(style: .notch, value: 0.56, transport: route)
            notch.housing = housing
            notch.notchLayout = .sides
            return HStack(spacing: 12) {
                notch
                sampleMeter(style: .compact, value: 0.12, transport: route)
            }
        }
        let meters = VStack(spacing: 8) {
            ForEach(models, id: \.self) { row($0) }
        }
        try await capture(meters, dark: true, size: NSSize(width: 620, height: 340), name: "bluetooth-volume")
    }
}
