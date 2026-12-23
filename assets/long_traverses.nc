; Long horizontal traverses — intra-segment cursor interpolation test
; Footprint: 285x172x38mm (matches complex_10k.nc)
; Purpose: few long linear moves to visually verify smooth cursor progression
G17 G21 G90

; Rapid to safe height
G0 Z38.000

; ===== PASS 1: Full-width raster at Z-5, Y=10..162, 20mm row spacing =====
M3 S12000
G4 P1.0
G0 X0.000 Y10.000
G1 Z-5.000 F300

; Long east-west traverses at F1500
G1 X285.000 Y10.000 F1500
G1 X285.000 Y30.000
G1 X0.000 Y30.000
G1 X0.000 Y50.000
G1 X285.000 Y50.000
G1 X285.000 Y70.000
G1 X0.000 Y70.000
G1 X0.000 Y90.000
G1 X285.000 Y90.000
G1 X285.000 Y110.000
G1 X0.000 Y110.000
G1 X0.000 Y130.000
G1 X285.000 Y130.000
G1 X285.000 Y150.000
G1 X0.000 Y150.000
G1 X0.000 Y162.000
G1 X285.000 Y162.000

; Retract
G0 Z38.000

; ===== PASS 2: Diagonal traverses at Z-15 =====
G0 X0.000 Y0.000
G1 Z-15.000 F300

G1 X285.000 Y172.000 F2000
G1 X0.000 Y172.000
G1 X285.000 Y0.000
G1 X0.000 Y0.000

; Retract
G0 Z38.000

; ===== PASS 3: Slow deep cuts at Z-30, fewer but very long =====
G0 X0.000 Y86.000
G1 Z-30.000 F200

G1 X285.000 Y86.000 F800
G0 Z-25.000
G0 X0.000 Y86.000
G1 Z-30.000 F200
G1 X285.000 Y86.000 F600

; Retract and finish
G0 Z38.000
G0 X0.000 Y0.000
M5
M30
