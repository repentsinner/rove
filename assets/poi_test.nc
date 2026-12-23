; POI test — G28/G30 home returns with basic geometry
G90 G94 G17 G21

; Rapid to start
G0 X0 Y0 Z5

; Cut a small square
S10000 M3
G1 Z-2 F500
G1 X40 F1200
G1 Y40
G1 X0
G1 Y0
G0 Z5

; G28 with intermediate point
G28 X0 Y0 Z0

; Second cut after homing
G0 X10 Y10 Z5
G1 Z-1 F400
G1 X30 F1000
G1 Y30
G0 Z5

; G30 direct (no intermediate point)
G30

M5
M30
