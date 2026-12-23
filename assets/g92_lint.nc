; G92 lint test — detection, G92.1 ignored, case sensitivity
G90 G94 G17 G21

G0 X0 Y0 Z5
S10000 M3

; Set work zero with G92 (should be flagged)
G92 X0 Y0 Z0

G1 Z-2 F500
G1 X40 F1200
G1 Y40
G1 X0
G1 Y0
G0 Z5

; Lowercase G92 offset (should be flagged)
g92 X10.0 Y10.0

G0 X0 Y0
G1 Z-1 F400
G1 X30 F1000
G1 Y30
G0 Z5

; Clear offset (should NOT be flagged)
G92.1

; G92 after clear (should be flagged)
G92 Z-2.0

G0 X10 Y10
G1 Z-2 F500
G1 X30 F1000
G1 Y30
G0 Z5

M5
M30
