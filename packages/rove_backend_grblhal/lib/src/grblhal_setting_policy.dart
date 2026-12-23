/// grblHAL settings that affect motion or safety and so are written only
/// while the machine is idle.
const Set<int> _idleOnlySettings = {
  0, // Step pulse time
  1, // Step idle delay
  2, // Step pulse invert
  3, // Step direction invert
  4, // Invert step enable pin
  5, // Invert limit pins
  20, // Soft limits enable
  21, // Hard limits enable
  22, // Homing cycle enable
  23, // Homing direction invert
  24, // Homing slow-speed
  25, // Homing fast-speed
  26, // Homing switch debounce delay
  27, // Homing switch pull-off distance
  100, // X-axis travel resolution
  101, // Y-axis travel resolution
  102, // Z-axis travel resolution
  110, // X-axis maximum rate
  111, // Y-axis maximum rate
  112, // Z-axis maximum rate
  120, // X-axis acceleration
  121, // Y-axis acceleration
  122, // Z-axis acceleration
  130, // X-axis maximum travel
  131, // Y-axis maximum travel
  132, // Z-axis maximum travel
};

/// Whether grblHAL setting [settingNumber] is written only while idle.
bool grblSettingRequiresIdle(int settingNumber) =>
    _idleOnlySettings.contains(settingNumber);

/// The operator-facing token of grblHAL setting [settingNumber].
String grblSettingToken(int settingNumber) => '\$$settingNumber';
