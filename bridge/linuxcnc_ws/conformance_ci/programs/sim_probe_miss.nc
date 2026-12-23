; A probe move that touches nothing: the interpreter faults at run time,
; after a move it had already committed
G21 G90 G17 G94
G10 L2 P1 X0 Y0 Z0
G54
G0 X0 Y0
G1 X-5 F300
G38.2 X-8 F120
G1 X-12 F300
G0 X0
M2
