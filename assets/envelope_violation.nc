; Envelope violation test fixture
; Coordinates are absurdly large — guaranteed to exceed any machine envelope.
; All Z values positive (above work zero).
G90 G21 G17
S12000 M3

; Start innocently enough
G0 X10.000 Y10.000
G0 Z5.000
G1 Z1.000 F500

; Now leave the building (X and Y way beyond travel)
G1 X9999.000 Y10.000 F2000
G1 X9999.000 Y8888.000
G1 X10.000 Y8888.000
G1 X10.000 Y10.000

; Return to start
G0 Z10.000
G0 X0.000 Y0.000

M5
M30
