; Focus Test — EasyGRBL
; 9 horizontal lines × 4 mm long
; Spacing: 0.5 mm
; Z step: 0.10 mm
; Power: 60%  (S600 / S1000)
; Speed: 3000 mm/min

G21 ; metric
G90 ; absolute
M5 S0 ; laser off
G0 X0 Y0 ; HOME

; line Y=0  Z=-0.40
G0 X0 Y0
G0 Z-0.40
M3 S600
G1 X4 F3000
M5

; line Y=0.5  Z=-0.30
G0 X0 Y0.5
G0 Z-0.30
M3 S600
G1 X4 F3000
M5

; line Y=1  Z=-0.20
G0 X0 Y1
G0 Z-0.20
M3 S600
G1 X4 F3000
M5

; line Y=1.5  Z=-0.10
G0 X0 Y1.5
G0 Z-0.10
M3 S600
G1 X4 F3000
M5

; line Y=2  Z=0.00
G0 X0 Y2
G0 Z0.00
M3 S600
G1 X4 F3000
M5

; line Y=2.5  Z=0.10
G0 X0 Y2.5
G0 Z0.10
M3 S600
G1 X4 F3000
M5

; line Y=3  Z=0.20
G0 X0 Y3
G0 Z0.20
M3 S600
G1 X4 F3000
M5

; line Y=3.5  Z=0.30
G0 X0 Y3.5
G0 Z0.30
M3 S600
G1 X4 F3000
M5

; line Y=4  Z=0.40
G0 X0 Y4
G0 Z0.40
M3 S600
G1 X4 F3000
M5

G0 X0 Y0 Z0 ; HOME
M5 S0
; End of Focus Test
