import EmulatorCore
import IOKit.hid
import SwiftUI

/// Optional session-only input. Restrict discovery to USB joystick and gamepad collections.
/// Scheduling on the main run loop keeps all callbacks on the same actor as gameplay.
@MainActor final class USBJoysticks: ObservableObject {
  static let shared = USBJoysticks()
  struct Port {
    let id: ObjectIdentifier
    let name: String
    var state = Joystick()
  }
  private var manager: IOHIDManager?
  @Published private(set) var enabled = false
  @Published private(set) var error = ""
  private(set) var ports = [Port?](repeating: nil, count: 2)

  func setEnabled(_ on: Bool) {
    guard enabled != on else { return }
    error = ""
    if let manager {
      IOHIDManagerUnscheduleFromRunLoop(
        manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      IOHIDManagerClose(manager, 0)
      self.manager = nil
      ports = [nil, nil]
      enabled = false
      return
    }
    let hid = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    let matching: [[String: Any]] = [4, 5].map {
      [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: $0, kIOHIDTransportKey: "USB"]
    }
    IOHIDManagerSetDeviceMatchingMultiple(hid, matching as CFArray)
    IOHIDManagerRegisterDeviceMatchingCallback(
      hid,
      { _, result, _, device in
        guard result == 0 else { return }
        MainActor.assumeIsolated { USBJoysticks.shared.attach(device) }
      }, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(
      hid,
      { _, _, _, device in
        MainActor.assumeIsolated {
          let source = USBJoysticks.shared
          if let slot = source.index(device) { source.ports[slot] = nil }
        }
      }, nil)
    IOHIDManagerRegisterInputValueCallback(
      hid,
      { _, result, _, value in
        guard result == 0 else { return }
        MainActor.assumeIsolated { USBJoysticks.shared.receive(value) }
      }, nil)
    guard IOHIDManagerOpen(hid, 0) == kIOReturnSuccess else {
      error = "Could not open USB joysticks. The keyboard and Mac gamepads are still available."
      IOHIDManagerClose(hid, 0)
      return
    }
    manager = hid
    enabled = true
    IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
  }

  private func index(_ device: IOHIDDevice) -> Int? {
    ports.firstIndex { $0?.id == ObjectIdentifier(device) }
  }

  private func attach(_ device: IOHIDDevice) {
    guard enabled, index(device) == nil, let i = ports.firstIndex(where: { $0 == nil }),
      IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String == "USB",
      !IOHIDDeviceConformsTo(device, 1, 6), !IOHIDDeviceConformsTo(device, 1, 2)
    else { return }
    let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
    ports[i] = Port(id: ObjectIdentifier(device), name: String((name ?? "USB joystick").prefix(60)))
  }

  private func receive(_ value: IOHIDValue) {
    let element = IOHIDValueGetElement(value)
    guard enabled, IOHIDValueGetLength(value) <= 4, let i = index(IOHIDElementGetDevice(element))
    else { return }
    ports[i]?.state.update(
      page: Int(IOHIDElementGetUsagePage(element)), usage: Int(IOHIDElementGetUsage(element)),
      value: IOHIDValueGetIntegerValue(value), low: IOHIDElementGetLogicalMin(element),
      high: IOHIDElementGetLogicalMax(element))
  }
}
