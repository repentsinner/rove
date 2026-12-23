; Pause points — where the program counter lands when a program holds
; Footprint: 100x40x10mm in absolute coordinates from the work origin
; Purpose: an M0 within the first lines, after non-motion lines, so the
; cursor should land on the M0 rather than the move before it; a long,
; slow move to pause by hand mid-move, where the cursor should stay on
; the move; and an M1, which holds only with optional stop on
G17 G21 G90 G94

; Rapid to the start, above the work
G0 Z10
G0 X0 Y0

; Square at Z5, then lines that do not move the machine
G1 Z5 F300
G1 X40 F600
G1 Y40
G1 X0
G1 Y0
M5
; The program pauses on the next line, with the cursor on it
M0

; One slow move of about a minute: press Pause partway along it
G1 X100 F100

; Optional stop: holds here only when optional stop is on
M1

G0 Z10
G0 X0 Y0
M2
