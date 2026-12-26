import AVFoundation
import CoreAudio
import EmulatorCore
import SwiftUI

struct SoundDevice: Identifiable {
  let id: String
  let name: String
  let number: AudioDeviceID

  private static func text(_ device: AudioDeviceID, _ key: AudioObjectPropertySelector) -> String? {
    var address = AudioObjectPropertyAddress(
      mSelector: key, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else {
      return nil
    }
    return value?.takeRetainedValue() as String?
  }
  static func outputs() -> [Self] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
      return []
    }
    var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else {
      return []
    }
    return devices.compactMap { d in
      var stream = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
      var bytes: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(d, &stream, 0, nil, &bytes) == noErr, bytes > 0,
        let uid = text(d, kAudioDevicePropertyDeviceUID),
        let label = text(d, kAudioObjectPropertyName)
      else { return nil }
      return SoundDevice(id: uid, name: label, number: d)
    }
  }
  static func route(_ engine: AVAudioEngine, to uid: String) -> Bool {
    guard !uid.isEmpty else { return true }
    guard var device = outputs().first(where: { $0.id == uid })?.number,
      let unit = engine.outputNode.audioUnit
    else { return false }
    return AudioUnitSetProperty(
      unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device,
      UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
  }
}

struct OutputPicker: View {
  @AppStorage private var choice: String
  init(console: ConsoleSystem) {
    _choice = AppStorage(wrappedValue: "", console.settingsKey("sound.output"))
  }
  @State private var devices: [SoundDevice] = []
  var body: some View {
    HStack {
      Picker("Playback device", selection: $choice) {
        Text("System default").tag("")
        ForEach(devices) { Text($0.name).tag($0.id) }
        if !choice.isEmpty && !devices.contains(where: { $0.id == choice }) {
          Text("Disconnected · using default").tag(choice)
        }
      }
      Button {
        devices = SoundDevice.outputs()
        Preferences.shared.changed?()
      } label: {
        Image(systemName: "arrow.clockwise")
      }.accessibilityLabel("Refresh output devices")
    }.onAppear { devices = SoundDevice.outputs() }.onChange(of: choice) {
      Preferences.shared.changed?()
    }
  }
}
