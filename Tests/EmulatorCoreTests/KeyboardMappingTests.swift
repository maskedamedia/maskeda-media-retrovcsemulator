import EmulatorCore
import Testing

@Test func spaceAndZFireWithoutResetting() {
  let mapping = KeyboardMapping()
  for held: Set<Int> in [[49], [6], [49, 6]] {
    #expect(mapping.input(held: held, port: 0) == RuntimeInputState(button1: true))
    #expect(mapping.input(held: held, port: 1) == RuntimeInputState())
  }
  #expect(mapping.input(held: [], port: 0) == RuntimeInputState())
  #expect(
    mapping.input(held: [49, 7, 2], port: 0)
      == RuntimeInputState(right: true, button1: true, button2: true))
}

@Test func consoleResetStillWorksSeparately() {
  let mapping = KeyboardMapping()
  for code in [36, 76] {
    #expect(mapping.input(held: [code], port: 0) == RuntimeInputState(start1: true))
    #expect(mapping.input(held: [code], port: 1) == RuntimeInputState())
  }
  #expect(
    mapping.input(held: [49], port: 0, reset: true)
      == RuntimeInputState(button1: true, start1: true))
  #expect(mapping.input(held: [], port: 1, reset: true) == RuntimeInputState())
}

@Test func explicitSpaceBindingsOverrideDefaults() {
  var keys = KeyboardMapping.defaults
  keys[12] = 49
  let customReset = KeyboardMapping(keys: keys)
  #expect(customReset.input(held: [49], port: 0) == RuntimeInputState(start1: true))
  #expect(customReset.action(76) == nil)
  keys[12] = 36
  keys[4] = 11
  #expect(KeyboardMapping(keys: keys).action(49) == nil)
  keys[10] = 49
  let second = KeyboardMapping(keys: keys)
  #expect(second.input(held: [49], port: 0) == RuntimeInputState())
  #expect(second.input(held: [49], port: 1) == RuntimeInputState(button1: true))
}

@Test func legacyAxesRespectAnalogModeAndKeyboard() {
  var stick = Joystick()
  stick.update(page: 1, usage: 48, value: 255, low: 0, high: 255)
  stick.update(page: 1, usage: 49, value: -32768, low: -32768, high: 32767)
  #expect(stick.x == 1 && stick.y == 1)
  var input = RuntimeInputState(button2: true)
  stick.apply(to: &input, analog: true, zone: 0.35, first: 1, second: 2, start: 0, select: 0)
  #expect(input == RuntimeInputState(button2: true))
  stick.apply(to: &input, analog: false, zone: 0.35, first: 1, second: 2, start: 0, select: 0)
  #expect(input == RuntimeInputState(up: true, right: true, button2: true))
  stick.update(page: 1, usage: 48, value: 128, low: 0, high: 255)
  stick.update(page: 1, usage: 49, value: 0, low: 0, high: 0)
  #expect(abs(stick.x) < 0.01 && stick.y == 0)
}

@Test func legacyHatAndButtonsReleaseAndRemap() {
  var stick = Joystick()
  stick.update(page: 1, usage: 57, value: 8, low: 1, high: 8)
  stick.update(page: 9, usage: 4, value: 1, low: 0, high: 1)
  var input = RuntimeInputState()
  stick.apply(to: &input, analog: true, zone: 0.3, first: 4, second: 2, start: 0, select: 0)
  #expect(input == RuntimeInputState(up: true, left: true, button1: true))
  stick.update(page: 1, usage: 57, value: 0, low: 1, high: 8)
  stick.update(page: 9, usage: 4, value: 0, low: 0, high: 1)
  #expect(stick.hat == nil && stick.buttons.isEmpty)
  stick.update(page: 1, usage: 57, value: 3, low: 0, high: 3)
  #expect(stick.hat == 6)
}

@Test func malformedJoystickDataAndKeyboardUsagesAreIgnored() {
  var stick = Joystick()
  stick.update(page: 1, usage: 57, value: .max, low: .min, high: .max)
  stick.update(page: 1, usage: 48, value: .max, low: 10, high: 50)
  stick.update(page: 7, usage: 1, value: 1, low: 0, high: 1)
  stick.update(page: 9, usage: 17, value: 1, low: 0, high: 1)
  #expect(stick.hat == nil && stick.buttons.isEmpty && stick.x == 0)
}
