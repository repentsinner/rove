; Through-cut test — shallow perimeter, inset through-cuts at multiple depths
; Origin: top/left/near corner (X0 Y0 Z0 = material surface)
; Footprint: 0–40 X, 0–40 Y (matches poi_test.nc)
G90 G94 G17 G21

; Rapid to start
G0 X0 Y0 Z5

; Shallow perimeter at Z=-1 — defines AABB X/Y, NOT a through-cut
S10000 M3
G1 Z-1 F500
G1 X40 F1200
G1 Y40
G1 X0
G1 Y0
G0 Z5

; Through-cut spiral inset from edges — should highlight magenta
; Pass 1: Z=-6, outermost inset rectangle
G0 X5 Y5
G1 Z-6 F500
G1 X35 F1200
G1 Y35
G1 X5
G1 Y5
G0 Z5

; Pass 2: Z=-8, middle inset rectangle
G0 X10 Y10
G1 Z-8 F500
G1 X30 F1200
G1 Y30
G1 X10
G1 Y10
G0 Z5

; Pass 3: Z=-10, innermost rectangle (deepest cut)
G0 X15 Y15
G1 Z-10 F500
G1 X25 F1200
G1 Y25
G1 X15
G1 Y15
G0 Z5

M5
M30
