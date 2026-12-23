/// Test support for code that parses grblHAL traffic.
library;

export 'src/hostile_inputs.dart';

/// Well-formed grblHAL lines, one or more of every message shape the
/// controller sends: the real lines a parser totality test damages
/// (§spec:seam-correctness-testing).
const List<String> grblSampleLines = [
  'ok',
  'error:9',
  'ALARM:1',
  "GrblHAL 1.1f ['\$' for help]",
  "Grbl 1.1f ['\$' for help]",
  '<Idle|MPos:0.000,0.000,0.000|Bf:15,128>',
  '<Idle|MPos:1.000,2.000,3.000|FS:0,0|WCO:0.000,0.000,0.000>',
  '<Run|MPos:10.000,20.000,-5.000|Bf:35,1023|FS:500,8000|Ov:100,100,100>',
  '<Hold:0|WPos:7.500,8.250,1.000|FS:0,0|Pn:PXYZ|A:SFM>',
  '<Alarm:11|MPos:0.000,0.000,0.000|Bf:0,0|Ln:42|WCS:G55>',
  '<Door:1|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|FS:0,0,0>',
  '<Tool|MPos:0.000,0.000,0.000,0.000|T:3|H:1,7|D:0|Sc:XYZ|TLR:1>',
  r'$0=10',
  r'$110=5000.000 (X-axis maximum rate, mm/min)',
  '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]',
  '[G54:1.000,2.000,3.000]',
  '[G92:0.000,0.000,0.000]',
  '[TLO:-12.500]',
  '[PRB:0.000,0.000,0.000:0]',
  '[MSG:Caution: Unlocked]',
  '[VER:1.1f.20250131:]',
  '[OPT:VNMSL,35,1024,3,0]',
  '[NEWOPT:ENUMS,RT+,HOME]',
  '[FIRMWARE:grblHAL]',
  '[DRIVER VERSION:230828]',
  '[BOARD:Reference board]',
  '[AXS:4:XYZA]',
  '[AUX IO:3,4,0,0]',
  '[IP:192.0.2.10]',
  '[NETCON:Websocket]',
  '[PLUGIN:MODBUS v0.14]',
  '[PIN:PB12,Emergency stop]',
  '[PINSTATE:DIN|P0|3|N|I|1]',
  '[SIGNALS:RST,FH,CYC]',
  '[SETTING:0|1|Step pulse time|microseconds|5|#0|2.0|25.0|0]',
  '[SETTING:30|4|Maximum spindle speed|RPM|6|#####0.000|||0]',
  '[SETTINGGROUP:1|0|General]',
  '[ALARMCODE:2||Soft limit alarm. G-code motion target exceeds machine travel.]',
  '[ERRORCODE:10||G-code value is not within valid range]',
];
