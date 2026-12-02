; ==============================================================================
; THE WIREFRAME DIMENSION
; ZX Spectrum 128K - Monochrome Generative Wireframe Demo
;
; Written in Z80 Assembly for PASMO (--tapbas compatible)
;
; Hardware target:
;   - ZX Spectrum 128K / +2 (Port 0x7FFD paging, Bank 5 & Bank 7 screens)
;   - Internal AY-3-8912 3-channel sound chip (Ports 0xFFFD / 0xBFFD)
;   - Strict monochrome output (Paper 0 Black, Ink 7 Bright White = 0x47)
; ==============================================================================

        ORG 0x8000

; ------------------------------------------------------------------------------
; HARDWARE & SYSTEM CONSTANTS
; ------------------------------------------------------------------------------
PORT_BORDER     EQU 0xFE
PORT_PAGING     EQU 0x7FFD
PORT_AY_REG     EQU 0xFFFD
PORT_AY_DATA    EQU 0xBFFD

SCR0_PIX        EQU 0x4000
SCR0_ATTR       EQU 0x5800
SCR1_PIX        EQU 0xC000
SCR1_ATTR       EQU 0xD800
BANKM_SYSVAR    EQU 0x5B5C

; Port 0x7FFD control bytes (Bank 7 paged at 0xC000, ROM 1 selected):
CFG_DISP_SCR0   EQU 0x17        ; Display Screen 0 (0x4000), draw to Screen 1
CFG_DISP_SCR1   EQU 0x1F        ; Display Screen 1 (0xC000), draw to Screen 0
ATTR_MONOCHROME EQU 0x47        ; Bright White Ink (7) on Black Paper (0)

; Engine Constants
NUM_RINGS       EQU 10
RING_VERTS      EQU 8
Z_NEAR_CLIP     EQU 24
Z_FAR_LIMIT     EQU 500
Z_RING_DESPAWN  EQU 10

NUM_VESSELS     EQU 3
VESSEL_VERTS    EQU 10
VESSEL_EDGES    EQU 15

STAGE_IDLE      EQU 0
STAGE_SEPARATE  EQU 1
STAGE_MORPH     EQU 2
STAGE_FORM      EQU 3
STAGE_FLIGHT    EQU 4
STAGE_DEPART    EQU 5

; ------------------------------------------------------------------------------
; IM2 VECTOR TABLE (0x8000 - 0x8100, 257 bytes of 0x81 -> 0x8181)
; Placed in uncontended RAM Bank 2 to avoid ULA snow and paging conflicts.
; ------------------------------------------------------------------------------
IM2_VECTOR_TAB:
        DS 257, 0x81
        DS 128, 0               ; Pad 0x8101..0x8180 to reach exact 0x8181

IM2_JUMP:
        JP IM2_ISR              ; Located at exact 0x8181

; ------------------------------------------------------------------------------
; MAIN ENTRY POINT (0x8184)
; ------------------------------------------------------------------------------
MAIN_ENTRY:
        DI
        LD SP, STACK_TOP

        XOR A
        OUT (PORT_BORDER), A

        LD A, CFG_DISP_SCR0
        LD (PORT7FFD_VAL), A
        LD (BANKM_SYSVAR), A
        LD BC, PORT_PAGING
        OUT (C), A

        CALL Init_Both_Screens
        CALL Music_Init

        LD A, 0x80
        LD I, A
        IM 2

        LD HL, 0x5A3D           ; Deterministic PRNG seed
        LD (PRNG_SEED), HL
        XOR A
        LD (FRAME_CNT_LO), A
        LD (FRAME_CNT_HI), A
        LD (DRAW_SCR_MASK), A

        EI

        CALL Show_Title_Screen

        ; Clear both buffers and prepare double-buffering (display Scr0, draw Scr1)
        XOR A
        LD (DRAW_SCR_MASK), A
        CALL Clear_Active_Screen
        LD A, 0x80
        LD (DRAW_SCR_MASK), A
        CALL Clear_Active_Screen

        CALL Init_Tunnel
        CALL Init_Vessels

; ------------------------------------------------------------------------------
; MAIN AUTONOMOUS DEMO LOOP
; ------------------------------------------------------------------------------
MAIN_LOOP:
        CALL Clear_Active_Screen
        CALL Update_Tunnel
        CALL Update_Vessels
        CALL Render_Tunnel
        CALL Render_Vessels
        CALL Swap_Screens
        JP MAIN_LOOP

; ------------------------------------------------------------------------------
; IM2 INTERRUPT SERVICE ROUTINE (50 Hz)
; ------------------------------------------------------------------------------
IM2_ISR:
        PUSH AF
        PUSH BC
        PUSH DE
        PUSH HL
        PUSH IX
        PUSH IY

        LD HL, (FRAME_CNT_LO)
        INC HL
        LD (FRAME_CNT_LO), HL

        CALL Music_Update

        POP IY
        POP IX
        POP HL
        POP DE
        POP BC
        POP AF
        EI
        RETI

; ------------------------------------------------------------------------------
; DOUBLE BUFFER SCREEN SWAP (VBlank synchronized)
; ------------------------------------------------------------------------------
Swap_Screens:
        HALT
        LD A, (PORT7FFD_VAL)
        XOR 0x08
        LD (PORT7FFD_VAL), A
        LD (BANKM_SYSVAR), A
        LD BC, PORT_PAGING
        OUT (C), A

        LD A, (DRAW_SCR_MASK)
        XOR 0x80
        LD (DRAW_SCR_MASK), A
        RET

; ------------------------------------------------------------------------------
; SCREEN INITIALIZATION & INTERRUPT-SAFE CHUNKED CLEAR
; ------------------------------------------------------------------------------
Init_Both_Screens:
        LD HL, SCR0_PIX
        LD DE, SCR0_PIX + 1
        LD BC, 6143
        LD (HL), 0
        LDIR

        LD HL, SCR0_ATTR
        LD DE, SCR0_ATTR + 1
        LD BC, 767
        LD (HL), ATTR_MONOCHROME
        LDIR

        LD HL, SCR1_PIX
        LD DE, SCR1_PIX + 1
        LD BC, 6143
        LD (HL), 0
        LDIR

        LD HL, SCR1_ATTR
        LD DE, SCR1_ATTR + 1
        LD BC, 767
        LD (HL), ATTR_MONOCHROME
        LDIR
        RET

Clear_Active_Screen:
        LD A, (DRAW_SCR_MASK)
        OR 0x58
        LD H, A
        LD L, 0
        LD DE, 0x0000
        LD B, 48                ; 48 * 128 = 6144 bytes
cas_chunk_loop:
        DI
        LD (SAVED_SP), SP
        LD SP, HL
        REPT 64
        PUSH DE
        ENDM
        LD HL, 0
        ADD HL, SP
        LD SP, (SAVED_SP)
        EI
        DJNZ cas_chunk_loop
        RET

; ------------------------------------------------------------------------------
; TITLE SCREEN PRESENTATION
; ------------------------------------------------------------------------------
Show_Title_Screen:
        XOR A
        LD (DRAW_SCR_MASK), A
        CALL Clear_Active_Screen

        ; Horizon rails & perspective corner lines
        LD HL, 16
        LD (LINE_X0), HL
        LD HL, 48
        LD (LINE_Y0), HL
        LD HL, 239
        LD (LINE_X1), HL
        LD HL, 48
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, 16
        LD (LINE_X0), HL
        LD HL, 142
        LD (LINE_Y0), HL
        LD HL, 239
        LD (LINE_X1), HL
        LD HL, 142
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, 0
        LD (LINE_X0), HL
        LD (LINE_Y0), HL
        LD HL, 48
        LD (LINE_X1), HL
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, 255
        LD (LINE_X0), HL
        LD HL, 0
        LD (LINE_Y0), HL
        LD HL, 207
        LD (LINE_X1), HL
        LD HL, 48
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, 0
        LD (LINE_X0), HL
        LD HL, 191
        LD (LINE_Y0), HL
        LD HL, 48
        LD (LINE_X1), HL
        LD HL, 142
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, 255
        LD (LINE_X0), HL
        LD HL, 191
        LD (LINE_Y0), HL
        LD HL, 207
        LD (LINE_X1), HL
        LD HL, 142
        LD (LINE_Y1), HL
        CALL Draw_Line_Clipped

        LD HL, STR_TITLE
        LD B, 4
        LD C, 74
        LD A, 1
        CALL Draw_Text_Line

        LD HL, STR_SUBTITLE
        LD B, 8
        LD C, 112
        XOR A
        CALL Draw_Text_Line

        LD B, 150               ; ~3 seconds at 50 Hz
sts_wait:
        HALT
        DJNZ sts_wait
        CALL Clear_Active_Screen
        RET

Draw_Text_Line:
        LD (TXT_DBL_H), A
dtl_loop:
        LD A, (HL)
        OR A
        RET Z
        PUSH HL
        PUSH BC
        CALL Draw_Char_8x8
        POP BC
        POP HL
        INC HL
        INC B
        JR dtl_loop

Draw_Char_8x8:
        SUB 32
        JR NC, dc_valid
        XOR A
dc_valid:
        CP 59
        JR C, dc_in_range
        XOR A
dc_in_range:
        LD L, A
        LD H, 0
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        LD DE, FONT_DATA
        ADD HL, DE
        EX DE, HL

        LD A, C
        LD C, B
        LD B, 8
dc_row_loop:
        PUSH BC
        PUSH AF
        CALL dc_plot_row
        POP AF
        INC A
        LD H, A
        LD A, (TXT_DBL_H)
        OR A
        LD A, H
        JR Z, dc_no_dbl
        PUSH AF
        CALL dc_plot_row
        POP AF
        INC A
dc_no_dbl:
        INC DE
        POP BC
        DJNZ dc_row_loop
        RET

dc_plot_row:
        PUSH DE
        LD L, A
        LD H, 0
        LD DE, SCR_Y_LO
        ADD HL, DE
        LD B, (HL)
        LD L, A
        LD H, 0
        LD DE, SCR_Y_HI
        ADD HL, DE
        LD H, (HL)
        LD A, B
        OR C
        LD L, A
        LD A, (DRAW_SCR_MASK)
        OR H
        LD H, A
        POP DE
        LD A, (DE)
        LD (HL), A
        RET

STR_TITLE:
        DB "THE WIREFRAME DIMENSION", 0
STR_SUBTITLE:
        DB "ZX SPECTRUM 128K", 0

; ------------------------------------------------------------------------------
; DETERMINISTIC 16-BIT GALOIS LFSR PRNG
; ------------------------------------------------------------------------------
Next_Random:
        LD HL, (PRNG_SEED)
        LD A, H
        OR L
        JR NZ, nr_nonzero
        LD HL, 0xACE1
nr_nonzero:
        SRL H
        RR L
        JR NC, nr_no_tap
        LD A, H
        XOR 0xB4
        LD H, A
nr_no_tap:
        LD (PRNG_SEED), HL
        LD A, L
        XOR H
        RET

; ------------------------------------------------------------------------------
; TRIGONOMETRIC LOOKUP & FIXED-POINT 32-BIT ARITHMETIC
; ------------------------------------------------------------------------------
Cos8:
        ADD A, 64
Sin8:
        PUSH HL
        PUSH DE
        LD L, A
        LD H, 0
        LD DE, SIN_TAB
        ADD HL, DE
        LD A, (HL)
        POP DE
        POP HL
        RET

Cos8_HL:
        ADD A, 64
Sin8_HL:
        CALL Sin8
        LD L, A
        RLCA
        SBC A, A
        LD H, A
        RET

; Signed 16x16 -> 32-bit multiply: BC * DE -> DE:HL
Mul16x16_S32:
        LD A, B
        XOR D
        PUSH AF

        BIT 7, B
        JR Z, mul_bc_pos
        XOR A
        SUB C
        LD C, A
        SBC A, A
        SUB B
        LD B, A
mul_bc_pos:
        BIT 7, D
        JR Z, mul_de_pos
        XOR A
        SUB E
        LD E, A
        SBC A, A
        SUB D
        LD D, A
mul_de_pos:
        LD HL, 0
        LD A, 16
mul_u_loop:
        BIT 0, E
        JR Z, mul_u_noadd
        ADD HL, BC
        JR mul_u_shift
mul_u_noadd:
        OR A
mul_u_shift:
        RR H
        RR L
        RR D
        RR E
        DEC A
        JR NZ, mul_u_loop

        EX DE, HL
        POP AF
        BIT 7, A
        RET Z

        XOR A
        SUB L
        LD L, A
        LD A, 0
        SBC A, H
        LD H, A
        LD A, 0
        SBC A, E
        LD E, A
        LD A, 0
        SBC A, D
        LD D, A
        RET

; Signed 32 / 16 -> 16-bit divide: DE:HL / BC -> HL
Div32x16_S16:
        LD A, B
        OR C
        JR NZ, div_nonzero
        LD HL, 0
        RET
div_nonzero:
        LD A, D
        XOR B
        PUSH AF

        BIT 7, D
        JR Z, div_num_pos
        XOR A
        SUB L
        LD L, A
        LD A, 0
        SBC A, H
        LD H, A
        LD A, 0
        SBC A, E
        LD E, A
        LD A, 0
        SBC A, D
        LD D, A
div_num_pos:
        BIT 7, B
        JR Z, div_den_pos
        XOR A
        SUB C
        LD C, A
        SBC A, A
        SUB B
        LD B, A
div_den_pos:
        PUSH HL
        LD H, D
        LD L, E
        OR A
        SBC HL, BC
        POP HL
        JR C, div_u_start
        LD HL, 0x7FFF
        JP div_apply_sign

div_u_start:
        LD A, 16
div_u_loop:
        ADD HL, HL
        RL E
        RL D
        JR C, div_u_sub
        PUSH HL
        LD H, D
        LD L, E
        OR A
        SBC HL, BC
        JR C, div_u_nosub
        LD D, H
        LD E, L
        POP HL
        INC L
        DEC A
        JR NZ, div_u_loop
        JR div_apply_sign

div_u_sub:
        PUSH HL
        LD H, D
        LD L, E
        OR A
        SBC HL, BC
        LD D, H
        LD E, L
        POP HL
        INC L
        DEC A
        JR NZ, div_u_loop
        JR div_apply_sign

div_u_nosub:
        POP HL
        DEC A
        JR NZ, div_u_loop

div_apply_sign:
        POP AF
        BIT 7, A
        RET Z
        XOR A
        SUB L
        LD L, A
        LD A, 0
        SBC A, H
        LD H, A
        RET

; ------------------------------------------------------------------------------
; 3D NEAR-PLANE Z-CLIPPING & PERSPECTIVE PROJECTION
; SCREEN_X = 128 + (X * 128) / Z, SCREEN_Y = 96 + (Y * 128) / Z
; ------------------------------------------------------------------------------
Draw_3D_Edge:
        LD HL, (EDGE_Z0)
        LD DE, Z_NEAR_CLIP
        OR A
        SBC HL, DE
        JP M, d3d_z0_near

        LD HL, (EDGE_Z1)
        LD DE, Z_NEAR_CLIP
        OR A
        SBC HL, DE
        JP M, d3d_clip_z1
        JP d3d_project_both

d3d_z0_near:
        LD HL, (EDGE_Z1)
        LD DE, Z_NEAR_CLIP
        OR A
        SBC HL, DE
        RET M
        CALL d3d_swap_endpoints

d3d_clip_z1:
        LD HL, (EDGE_Z1)
        LD DE, (EDGE_Z0)
        OR A
        SBC HL, DE
        LD (CLIP3D_DEN), HL

        LD HL, Z_NEAR_CLIP
        OR A
        SBC HL, DE
        LD (CLIP3D_NUM), HL

        LD HL, (EDGE_X1)
        LD DE, (EDGE_X0)
        OR A
        SBC HL, DE
        LD B, H
        LD C, L
        LD DE, (CLIP3D_NUM)
        CALL Mul16x16_S32
        LD BC, (CLIP3D_DEN)
        CALL Div32x16_S16
        LD DE, (EDGE_X0)
        ADD HL, DE
        LD (EDGE_X1), HL

        LD HL, (EDGE_Y1)
        LD DE, (EDGE_Y0)
        OR A
        SBC HL, DE
        LD B, H
        LD C, L
        LD DE, (CLIP3D_NUM)
        CALL Mul16x16_S32
        LD BC, (CLIP3D_DEN)
        CALL Div32x16_S16
        LD DE, (EDGE_Y0)
        ADD HL, DE
        LD (EDGE_Y1), HL

        LD HL, Z_NEAR_CLIP
        LD (EDGE_Z1), HL

d3d_project_both:
        LD HL, (EDGE_X0)
        LD BC, (EDGE_Z0)
        CALL Project_Coord_128
        LD DE, 128
        ADD HL, DE
        CALL Clamp_Proj_Range
        LD (LINE_X0), HL

        LD HL, (EDGE_Y0)
        LD BC, (EDGE_Z0)
        CALL Project_Coord_128
        LD DE, 96
        ADD HL, DE
        CALL Clamp_Proj_Range
        LD (LINE_Y0), HL

        LD HL, (EDGE_X1)
        LD BC, (EDGE_Z1)
        CALL Project_Coord_128
        LD DE, 128
        ADD HL, DE
        CALL Clamp_Proj_Range
        LD (LINE_X1), HL

        LD HL, (EDGE_Y1)
        LD BC, (EDGE_Z1)
        CALL Project_Coord_128
        LD DE, 96
        ADD HL, DE
        CALL Clamp_Proj_Range
        LD (LINE_Y1), HL

        JP Draw_Line_Clipped

d3d_swap_endpoints:
        LD HL, (EDGE_X0)
        LD DE, (EDGE_X1)
        LD (EDGE_X0), DE
        LD (EDGE_X1), HL
        LD HL, (EDGE_Y0)
        LD DE, (EDGE_Y1)
        LD (EDGE_Y0), DE
        LD (EDGE_Y1), HL
        LD HL, (EDGE_Z0)
        LD DE, (EDGE_Z1)
        LD (EDGE_Z0), DE
        LD (EDGE_Z1), HL
        RET

Project_Coord_128:
        LD A, H
        RLCA
        SBC A, A
        LD D, A
        LD E, A
        LD A, 7
pc128_shl:
        ADD HL, HL
        RL E
        RL D
        DEC A
        JR NZ, pc128_shl
        JP Div32x16_S16

Clamp_Proj_Range:
        BIT 7, H
        JR NZ, cpr_neg
        LD A, H
        CP 8
        RET C
        LD HL, 2047
        RET
cpr_neg:
        LD A, H
        CP 0xF8
        RET NC
        LD HL, -2048
        RET

; ------------------------------------------------------------------------------
; 2D COHEN-SUTHERLAND LINE CLIPPER (0..255 x 0..191)
; ------------------------------------------------------------------------------
Draw_Line_Clipped:
        LD B, 4
dlc_loop:
        PUSH BC
        LD HL, (LINE_X0)
        LD DE, (LINE_Y0)
        CALL Compute_Outcode
        LD C, A

        LD HL, (LINE_X1)
        LD DE, (LINE_Y1)
        CALL Compute_Outcode
        LD B, A

        OR C
        JR NZ, dlc_not_accept
        POP BC
        JP Draw_Bresenham_Line

dlc_not_accept:
        LD A, B
        AND C
        JR Z, dlc_clip_step
        POP BC
        RET

dlc_clip_step:
        LD A, C
        OR A
        JR NZ, dlc_p0_out
        CALL dlc_swap_2d
        LD C, B
dlc_p0_out:
        BIT 3, C
        JR Z, dlc_chk_top
        LD HL, 191
        CALL dlc_clip_y
        JR dlc_next
dlc_chk_top:
        BIT 2, C
        JR Z, dlc_chk_right
        LD HL, 0
        CALL dlc_clip_y
        JR dlc_next
dlc_chk_right:
        BIT 1, C
        JR Z, dlc_chk_left
        LD HL, 255
        CALL dlc_clip_x
        JR dlc_next
dlc_chk_left:
        LD HL, 0
        CALL dlc_clip_x
dlc_next:
        POP BC
        DEC B
        JP NZ, dlc_loop
        RET

dlc_clip_y:
        PUSH HL
        LD DE, (LINE_Y0)
        OR A
        SBC HL, DE
        PUSH HL
        LD HL, (LINE_Y1)
        OR A
        SBC HL, DE
        LD (CLIP2D_DEN), HL
        LD HL, (LINE_X1)
        LD DE, (LINE_X0)
        OR A
        SBC HL, DE
        LD B, H
        LD C, L
        POP DE
        CALL Mul16x16_S32
        LD BC, (CLIP2D_DEN)
        CALL Div32x16_S16
        LD DE, (LINE_X0)
        ADD HL, DE
        LD (LINE_X0), HL
        POP HL
        LD (LINE_Y0), HL
        RET

dlc_clip_x:
        PUSH HL
        LD DE, (LINE_X0)
        OR A
        SBC HL, DE
        PUSH HL
        LD HL, (LINE_X1)
        OR A
        SBC HL, DE
        LD (CLIP2D_DEN), HL
        LD HL, (LINE_Y1)
        LD DE, (LINE_Y0)
        OR A
        SBC HL, DE
        LD B, H
        LD C, L
        POP DE
        CALL Mul16x16_S32
        LD BC, (CLIP2D_DEN)
        CALL Div32x16_S16
        LD DE, (LINE_Y0)
        ADD HL, DE
        LD (LINE_Y0), HL
        POP HL
        LD (LINE_X0), HL
        RET

dlc_swap_2d:
        LD HL, (LINE_X0)
        LD DE, (LINE_X1)
        LD (LINE_X0), DE
        LD (LINE_X1), HL
        LD HL, (LINE_Y0)
        LD DE, (LINE_Y1)
        LD (LINE_Y0), DE
        LD (LINE_Y1), HL
        RET

Compute_Outcode:
        XOR A
        BIT 7, H
        JR Z, co_x_pos
        OR 0x01
        JR co_chk_y
co_x_pos:
        LD A, H
        OR A
        JR Z, co_x_ok
        LD A, 0x02
        JR co_chk_y
co_x_ok:
        XOR A
co_chk_y:
        BIT 7, D
        JR Z, co_y_pos
        OR 0x04
        RET
co_y_pos:
        LD H, A
        LD A, D
        OR A
        JR NZ, co_y_gt191
        LD A, E
        CP 192
        JR NC, co_y_gt191
        LD A, H
        RET
co_y_gt191:
        LD A, H
        OR 0x08
        RET

; ------------------------------------------------------------------------------
; FAST TOP-TO-BOTTOM BRESENHAM LINE RENDERER
; ------------------------------------------------------------------------------
Draw_Bresenham_Line:
        LD A, (LINE_Y0)
        LD B, A
        LD A, (LINE_Y1)
        CP B
        JR NC, dbl_y_ordered

        LD C, A
        LD A, B
        LD (LINE_Y1), A
        LD A, C
        LD (LINE_Y0), A

        LD A, (LINE_X0)
        LD C, A
        LD A, (LINE_X1)
        LD (LINE_X0), A
        LD A, C
        LD (LINE_X1), A

dbl_y_ordered:
        LD A, (LINE_Y0)
        LD B, A
        LD A, (LINE_Y1)
        SUB B
        LD E, A

        PUSH DE
        LD L, B
        LD H, 0
        LD DE, SCR_Y_LO
        ADD HL, DE
        LD A, (HL)
        LD L, B
        LD H, 0
        LD DE, SCR_Y_HI
        ADD HL, DE
        LD H, (HL)
        LD B, A
        LD A, (DRAW_SCR_MASK)
        OR H
        LD H, A

        LD A, (LINE_X0)
        LD D, A
        SRL A
        SRL A
        SRL A
        OR B
        LD L, A

        LD A, D
        AND 0x07
        LD DE, BIT_MASK_TAB
        ADD A, E
        LD E, A
        JR NC, dbl_mask_nc
        INC D
dbl_mask_nc:
        LD A, (DE)
        LD C, A
        POP DE

        LD A, (HL)
        OR C
        LD (HL), A

        LD A, (LINE_X0)
        LD B, A
        LD A, (LINE_X1)
        SUB B
        JP C, dbl_x_neg

        LD D, A
        OR E
        RET Z

        LD A, D
        CP E
        JR C, dbl_ymaj_xp

        LD B, D
        LD A, D
        SRL A
        EX AF, AF'
dbl_xmaj_xp_loop:
        RRC C
        JR NC, dbl_xmxp_noincL
        INC L
dbl_xmxp_noincL:
        EX AF, AF'
        SUB E
        JR NC, dbl_xmxp_noy
        ADD A, D
        EX AF, AF'
        INC H
        LD A, H
        AND 0x07
        JR NZ, dbl_xmxp_plot
        LD A, L
        ADD A, 32
        LD L, A
        JR C, dbl_xmxp_plot
        LD A, H
        SUB 8
        LD H, A
        JR dbl_xmxp_plot
dbl_xmxp_noy:
        EX AF, AF'
dbl_xmxp_plot:
        LD A, (HL)
        OR C
        LD (HL), A
        DJNZ dbl_xmaj_xp_loop
        RET

dbl_ymaj_xp:
        LD B, E
        LD A, E
        SRL A
        EX AF, AF'
dbl_ymaj_xp_loop:
        INC H
        LD A, H
        AND 0x07
        JR NZ, dbl_ymxp_down_ok
        LD A, L
        ADD A, 32
        LD L, A
        JR C, dbl_ymxp_down_ok
        LD A, H
        SUB 8
        LD H, A
dbl_ymxp_down_ok:
        EX AF, AF'
        SUB D
        JR NC, dbl_ymxp_nox
        ADD A, E
        EX AF, AF'
        RRC C
        JR NC, dbl_ymxp_plot
        INC L
        JR dbl_ymxp_plot
dbl_ymxp_nox:
        EX AF, AF'
dbl_ymxp_plot:
        LD A, (HL)
        OR C
        LD (HL), A
        DJNZ dbl_ymaj_xp_loop
        RET

dbl_x_neg:
        NEG
        LD D, A
        CP E
        JR C, dbl_ymaj_xn

        LD B, D
        LD A, D
        SRL A
        EX AF, AF'
dbl_xmaj_xn_loop:
        RLC C
        JR NC, dbl_xmxn_nodecL
        DEC L
dbl_xmxn_nodecL:
        EX AF, AF'
        SUB E
        JR NC, dbl_xmxn_noy
        ADD A, D
        EX AF, AF'
        INC H
        LD A, H
        AND 0x07
        JR NZ, dbl_xmxn_plot
        LD A, L
        ADD A, 32
        LD L, A
        JR C, dbl_xmxn_plot
        LD A, H
        SUB 8
        LD H, A
        JR dbl_xmxn_plot
dbl_xmxn_noy:
        EX AF, AF'
dbl_xmxn_plot:
        LD A, (HL)
        OR C
        LD (HL), A
        DJNZ dbl_xmaj_xn_loop
        RET

dbl_ymaj_xn:
        LD B, E
        LD A, E
        SRL A
        EX AF, AF'
dbl_ymaj_xn_loop:
        INC H
        LD A, H
        AND 0x07
        JR NZ, dbl_ymxn_down_ok
        LD A, L
        ADD A, 32
        LD L, A
        JR C, dbl_ymxn_down_ok
        LD A, H
        SUB 8
        LD H, A
dbl_ymxn_down_ok:
        EX AF, AF'
        SUB D
        JR NC, dbl_ymxn_nox
        ADD A, E
        EX AF, AF'
        RLC C
        JR NC, dbl_ymxn_plot
        DEC L
        JR dbl_ymxn_plot
dbl_ymxn_nox:
        EX AF, AF'
dbl_ymxn_plot:
        LD A, (HL)
        OR C
        LD (HL), A
        DJNZ dbl_ymaj_xn_loop
        RET

BIT_MASK_TAB:
        DB 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01

; ------------------------------------------------------------------------------
; PROCEDURAL TUNNEL ENGINE
; ------------------------------------------------------------------------------
RING_STRIDE     EQU 16

Init_Tunnel:
        XOR A
        LD (TUN_PHASE_X), A
        LD (TUN_PHASE_Y), A
        LD (TUN_TWIST_ACC), A
        LD (TUN_TWIST_WAVE), A
        LD (TUN_SHAPE_CUR), A
        LD (TUN_SECTION_CNT), A
        LD A, 5
        LD (TUN_SPEED), A
        LD A, 64
        LD (TUN_BASE_RAD), A
        LD HL, 0
        LD (CAM_X), HL
        LD (CAM_Y), HL

        LD HL, 32
        LD (GEN_RING_Z), HL
        LD IX, RING_ARRAY
        LD B, NUM_RINGS
it_loop:
        PUSH BC
        PUSH IX
        CALL Generate_Ring_At_IX
        POP IX
        CALL Next_Random
        AND 0x0F
        ADD A, 42
        LD E, A
        LD D, 0
        LD HL, (GEN_RING_Z)
        ADD HL, DE
        LD (GEN_RING_Z), HL

        LD DE, RING_STRIDE
        ADD IX, DE
        POP BC
        DJNZ it_loop
        RET

Generate_Ring_At_IX:
        LD HL, (GEN_RING_Z)
        LD (IX+0), L
        LD (IX+1), H

        LD A, (TUN_PHASE_X)
        ADD A, 11
        LD (TUN_PHASE_X), A
        CALL Sin8_HL
        LD D, H
        LD E, L
        SRA D
        RR E
        SRA D
        RR E
        OR A
        SBC HL, DE
        LD (IX+2), L
        LD (IX+3), H

        LD A, (TUN_PHASE_Y)
        ADD A, 7
        LD (TUN_PHASE_Y), A
        CALL Cos8_HL
        SRA H
        RR L
        LD (IX+4), L
        LD (IX+5), H

        LD A, (TUN_SECTION_CNT)
        INC A
        LD (TUN_SECTION_CNT), A
        AND 0x07
        JR NZ, gr_keep_shape

        CALL Next_Random
        AND 0x07
        LD (TUN_SHAPE_CUR), A

        CALL Next_Random
        AND 0x1F
        ADD A, 48
        LD (TUN_BASE_RAD), A

        CALL Next_Random
        AND 0x1F
        LD B, A
        LD A, (TUN_PHASE_X)
        ADD A, B
        LD (TUN_PHASE_X), A

gr_keep_shape:
        LD A, (TUN_PHASE_Y)
        CALL Sin8
        SRA A
        SRA A
        SRA A
        LD B, A
        LD A, (TUN_BASE_RAD)
        ADD A, B
        CP 36
        JR NC, gr_rad_min_ok
        LD A, 36
gr_rad_min_ok:
        CP 96
        JR C, gr_rad_max_ok
        LD A, 96
gr_rad_max_ok:
        LD (IX+6), A

        LD A, (TUN_TWIST_WAVE)
        ADD A, 9
        LD (TUN_TWIST_WAVE), A
        CALL Sin8
        SRA A
        SRA A
        SRA A
        SRA A
        LD B, A
        LD A, (TUN_TWIST_ACC)
        ADD A, B
        LD (TUN_TWIST_ACC), A
        LD (IX+7), A

        LD A, (TUN_SHAPE_CUR)
        LD (IX+8), A
        XOR A
        LD (IX+9), A

        CALL Next_Random
        AND 0x01
        LD (IX+10), A

        CALL Next_Random
        LD (IX+11), A
        RET

Update_Tunnel:
        LD A, (FRAME_CNT_LO)
        SRL A
        CALL Sin8
        SRA A
        SRA A
        SRA A
        SRA A
        SRA A
        ADD A, 6
        CP 4
        JR NC, ut_spd_ok
        LD A, 4
ut_spd_ok:
        LD (TUN_SPEED), A

        LD IX, RING_ARRAY + RING_STRIDE
        LD L, (IX+2)
        LD H, (IX+3)
        LD DE, (CAM_X)
        OR A
        SBC HL, DE
        SRA H
        RR L
        SRA H
        RR L
        SRA H
        RR L
        ADD HL, DE
        LD (CAM_X), HL

        LD L, (IX+4)
        LD H, (IX+5)
        LD DE, (CAM_Y)
        OR A
        SBC HL, DE
        SRA H
        RR L
        SRA H
        RR L
        SRA H
        RR L
        ADD HL, DE
        LD (CAM_Y), HL

        LD A, (FRAME_CNT_LO)
        CALL Sin8
        SRA A
        SRA A
        SRA A
        SRA A
        SRA A
        LD C, A

        LD IX, RING_ARRAY
        LD B, NUM_RINGS
        LD A, (TUN_SPEED)
        LD E, A
        LD D, 0
ut_ring_loop:
        LD L, (IX+0)
        LD H, (IX+1)
        OR A
        SBC HL, DE
        LD (IX+0), L
        LD (IX+1), H

        LD A, (IX+7)
        ADD A, C
        LD (IX+7), A

        LD HL, RING_STRIDE
        EX DE, HL
        ADD IX, DE
        EX DE, HL
        DJNZ ut_ring_loop

        LD IX, RING_ARRAY
        LD L, (IX+0)
        LD H, (IX+1)
        LD DE, Z_RING_DESPAWN
        OR A
        SBC HL, DE
        RET NC

        LD HL, RING_ARRAY + RING_STRIDE
        LD DE, RING_ARRAY
        LD BC, NUM_RINGS * RING_STRIDE - RING_STRIDE
        LDIR

        LD IX, RING_ARRAY + 8 * RING_STRIDE
        LD L, (IX+0)
        LD H, (IX+1)
        PUSH HL
        CALL Next_Random
        AND 0x0F
        ADD A, 42
        LD E, A
        LD D, 0
        POP HL
        ADD HL, DE
        LD (GEN_RING_Z), HL

        LD IX, RING_ARRAY + 9 * RING_STRIDE
        CALL Generate_Ring_At_IX
        RET

Build_Ring_Vertices:
        LD L, (IX+2)
        LD H, (IX+3)
        LD DE, (CAM_X)
        OR A
        SBC HL, DE
        LD (BRV_CX), HL

        LD L, (IX+4)
        LD H, (IX+5)
        LD DE, (CAM_Y)
        OR A
        SBC HL, DE
        LD (BRV_CY), HL

        LD L, (IX+0)
        LD H, (IX+1)
        LD (BRV_Z), HL

        LD A, (IX+8)
        AND 0x07
        LD L, A
        LD H, 0
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        LD DE, RING_SHAPES_TAB
        ADD HL, DE

        LD B, RING_VERTS
brv_v_loop:
        PUSH BC
        LD A, (HL)
        INC HL
        ADD A, (IX+7)
        LD (BRV_ANG), A
        LD E, (HL)
        INC HL
        PUSH HL

        LD C, (IX+6)
        LD A, (IX+8)
        CP 5
        JR NZ, brv_no_irreg
        LD A, (IX+11)
        ADD A, B
        AND 0x1F
        SUB 16
        ADD A, C
        CP 24
        JR NC, brv_ir_min
        LD A, 24
brv_ir_min:
        LD C, A
brv_no_irreg:
        LD HL, 0
        LD B, 0
        LD A, 8
brv_mul8:
        ADD HL, HL
        SLA E
        JR NC, brv_m_noadd
        ADD HL, BC
brv_m_noadd:
        DEC A
        JR NZ, brv_mul8
        ADD HL, HL
        LD A, H
        LD (BRV_RAD), A

        LD A, (BRV_ANG)
        CALL Cos8_HL
        LD B, H
        LD C, L
        LD A, (BRV_RAD)
        LD E, A
        LD D, 0
        CALL Mul16x16_S32
        ADD HL, HL
        RL E
        LD L, H
        LD H, E
        LD DE, (BRV_CX)
        ADD HL, DE
        LD (IY+0), L
        LD (IY+1), H

        LD A, (BRV_ANG)
        CALL Sin8_HL
        LD B, H
        LD C, L
        LD A, (BRV_RAD)
        LD E, A
        LD D, 0
        CALL Mul16x16_S32
        ADD HL, HL
        RL E
        LD L, H
        LD H, E
        LD DE, (BRV_CY)
        ADD HL, DE
        LD (IY+2), L
        LD (IY+3), H

        LD HL, (BRV_Z)
        LD (IY+4), L
        LD (IY+5), H

        LD DE, 6
        ADD IY, DE
        POP HL
        POP BC
        DEC B
        JP NZ, brv_v_loop
        RET

Render_Tunnel:
        LD IX, RING_ARRAY
        LD IY, RING_BUF_A
        CALL Build_Ring_Vertices

        LD IX, RING_ARRAY
        LD A, (IX+9)
        OR A
        JR NZ, rt_skip_r0_ring
        LD IY, RING_BUF_A
        LD A, (IX+8)
        CALL Draw_Ring_Cross_Section
rt_skip_r0_ring:

        LD HL, RING_BUF_A
        LD (RT_PREV_BUF), HL
        LD HL, RING_BUF_B
        LD (RT_CURR_BUF), HL

        LD IX, RING_ARRAY
        LD B, NUM_RINGS - 1
        XOR A
        LD (RT_RING_IDX), A

rt_seg_loop:
        PUSH BC
        PUSH IX

        LD DE, RING_STRIDE
        ADD IX, DE
        LD IY, (RT_CURR_BUF)
        CALL Build_Ring_Vertices

        POP IX
        PUSH IX

        LD DE, RING_STRIDE
        ADD IX, DE
        LD A, (IX+9)
        OR A
        JR NZ, rt_skip_curr_ring
        LD IY, (RT_CURR_BUF)
        LD A, (IX+8)
        CALL Draw_Ring_Cross_Section
rt_skip_curr_ring:

        POP IX
        PUSH IX

        LD A, (IX+9)
        OR (IX+25)              ; Next ring's BREAK flag (RING_STRIDE + 9 = 25)
        JR NZ, rt_skip_rails

        LD A, (RT_RING_IDX)
        CP 6
        JR C, rt_full_rails

        LD C, 2
        CALL Draw_Longitudinal_Rails
        JR rt_skip_rails

rt_full_rails:
        LD C, 1
        CALL Draw_Longitudinal_Rails

        LD A, (RT_RING_IDX)
        CP 5
        JR NC, rt_skip_rails
        LD A, (IX+10)
        OR A
        JR Z, rt_skip_rails
        CALL Draw_Diagonal_Struts

rt_skip_rails:
        LD HL, (RT_PREV_BUF)
        LD DE, (RT_CURR_BUF)
        LD (RT_PREV_BUF), DE
        LD (RT_CURR_BUF), HL

        LD A, (RT_RING_IDX)
        INC A
        LD (RT_RING_IDX), A

        POP IX
        LD DE, RING_STRIDE
        ADD IX, DE
        POP BC
        DEC B
        JP NZ, rt_seg_loop
        RET

Draw_Ring_Cross_Section:
        AND 0x07
        LD L, A
        LD H, 0
        ADD HL, HL
        LD DE, RING_EDGE_PTRS
        ADD HL, DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        EX DE, HL
drcs_loop:
        LD A, (HL)
        CP 0xFF
        RET Z
        INC HL
        LD B, A
        LD C, (HL)
        INC HL
        PUSH HL
        PUSH IY
        CALL Load_Vertex_Pair_From_IY
        CALL Draw_3D_Edge
        POP IY
        POP HL
        JR drcs_loop

Draw_Longitudinal_Rails:
        XOR A
dlr_loop:
        CP RING_VERTS
        RET NC
        PUSH AF
        PUSH BC
        LD HL, (RT_PREV_BUF)
        CALL Load_Vertex_From_HL_To_P0
        LD HL, (RT_CURR_BUF)
        CALL Load_Vertex_From_HL_To_P1
        CALL Draw_3D_Edge
        POP BC
        POP AF
        ADD A, C
        JR dlr_loop

Draw_Diagonal_Struts:
        XOR A
dds_loop:
        CP RING_VERTS
        RET NC
        PUSH AF
        LD HL, (RT_PREV_BUF)
        CALL Load_Vertex_From_HL_To_P0
        INC A
        AND 0x07
        LD HL, (RT_CURR_BUF)
        CALL Load_Vertex_From_HL_To_P1
        CALL Draw_3D_Edge
        POP AF
        ADD A, 2
        JR dds_loop

Load_Vertex_Pair_From_IY:
        PUSH IY
        POP HL
        LD A, B
        PUSH HL
        PUSH BC
        CALL Load_Vertex_From_HL_To_P0
        POP BC
        POP HL
        LD A, C
        JP Load_Vertex_From_HL_To_P1

Load_Vertex_From_HL_To_P0:
        PUSH AF
        ADD A, A
        LD E, A
        ADD A, A
        ADD A, E
        LD E, A
        LD D, 0
        ADD HL, DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        LD (EDGE_X0), DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        LD (EDGE_Y0), DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        LD (EDGE_Z0), DE
        POP AF
        RET

Load_Vertex_From_HL_To_P1:
        PUSH AF
        ADD A, A
        LD E, A
        ADD A, A
        ADD A, E
        LD E, A
        LD D, 0
        ADD HL, DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        LD (EDGE_X1), DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        LD (EDGE_Y1), DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        LD (EDGE_Z1), DE
        POP AF
        RET

; ------------------------------------------------------------------------------
; BREAKAWAY SPACECRAFT ENGINE (5-STAGE TRANSFORMATION & FLIGHT)
; ------------------------------------------------------------------------------
VESSEL_STRIDE   EQU 88

Init_Vessels:
        LD HL, VESSEL_ARRAY
        LD DE, VESSEL_ARRAY + 1
        LD BC, NUM_VESSELS * VESSEL_STRIDE - 1
        LD (HL), 0
        LDIR
        LD A, 40
        LD (VESSEL_SPAWN_TMR), A
        RET

Update_Vessels:
        LD A, (VESSEL_SPAWN_TMR)
        OR A
        JR Z, uv_try_spawn
        DEC A
        LD (VESSEL_SPAWN_TMR), A
        JR uv_update_slots

uv_try_spawn:
        CALL Try_Spawn_Breakaway_Vessel
        CALL Next_Random
        AND 0x3F
        ADD A, 35
        LD (VESSEL_SPAWN_TMR), A

uv_update_slots:
        LD IX, VESSEL_ARRAY
        LD B, NUM_VESSELS
uv_slot_loop:
        PUSH BC
        PUSH IX
        LD A, (IX+0)
        OR A
        CALL NZ, Update_Single_Vessel
        POP IX
        LD DE, VESSEL_STRIDE
        ADD IX, DE
        POP BC
        DJNZ uv_slot_loop
        RET

Try_Spawn_Breakaway_Vessel:
        LD IX, VESSEL_ARRAY
        LD B, NUM_VESSELS
tsb_find_slot:
        LD A, (IX+0)
        OR A
        JR Z, tsb_got_slot
        LD DE, VESSEL_STRIDE
        ADD IX, DE
        DJNZ tsb_find_slot
        RET

tsb_got_slot:
        CALL Next_Random
        AND 0x01
        ADD A, 5
        LD L, A
        LD H, 0
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        LD DE, RING_ARRAY
        ADD HL, DE
        PUSH HL
        POP IY

        LD A, (IY+9)
        OR A
        RET NZ

        LD (IY+9), 1

        LD (IX+0), STAGE_SEPARATE
        CALL Next_Random
        AND 0x07
        CP 5
        JR C, tsb_type_ok
        SUB 5
tsb_type_ok:
        LD (IX+1), A
        LD (IX+2), 0
        LD (IX+3), 24

        LD L, (IY+2)
        LD H, (IY+3)
        LD (IX+4), L
        LD (IX+5), H
        LD L, (IY+4)
        LD H, (IY+5)
        LD (IX+6), L
        LD (IX+7), H
        LD L, (IY+0)
        LD H, (IY+1)
        LD (IX+8), L
        LD (IX+9), H

        CALL Next_Random
        AND 0x03
        SUB 1
        LD (IX+10), A
        CALL Next_Random
        AND 0x03
        SUB 1
        LD (IX+11), A
        LD (IX+12), 2

        LD A, (IY+7)
        LD (IX+13), 0
        LD (IX+14), 0
        LD (IX+15), A

        CALL Next_Random
        AND 0x07
        SUB 3
        LD (IX+16), A
        CALL Next_Random
        AND 0x03
        SUB 2
        LD (IX+17), A

        LD A, (IY+6)
        LD (IX+18), A
        LD A, (IY+8)
        LD (IX+19), A

        PUSH IX
        PUSH IY
        POP IX
        LD IY, RING_BUF_A
        CALL Build_Ring_Vertices
        POP IX

        LD HL, RING_BUF_A
        PUSH IX
        POP DE
        LD BC, 20
        EX DE, HL
        ADD HL, BC
        EX DE, HL

        LD C, (IX+4)
        LD B, (IX+5)
        LD (TSB_RX), BC
        LD C, (IX+6)
        LD B, (IX+7)
        LD (TSB_RY), BC

        LD B, RING_VERTS
tsb_copy_v:
        PUSH BC
        LD C, (HL)
        INC HL
        LD B, (HL)
        INC HL
        PUSH HL
        LD HL, (TSB_RX)
        PUSH DE
        LD DE, (CAM_X)
        OR A
        SBC HL, DE
        EX DE, HL
        LD H, B
        LD L, C
        OR A
        SBC HL, DE
        POP DE
        EX DE, HL
        LD (HL), E
        INC HL
        LD (HL), D
        INC HL
        EX DE, HL
        POP HL

        LD C, (HL)
        INC HL
        LD B, (HL)
        INC HL
        PUSH HL
        LD HL, (TSB_RY)
        PUSH DE
        LD DE, (CAM_Y)
        OR A
        SBC HL, DE
        EX DE, HL
        LD H, B
        LD L, C
        OR A
        SBC HL, DE
        POP DE
        EX DE, HL
        LD (HL), E
        INC HL
        LD (HL), D
        INC HL
        EX DE, HL
        POP HL

        INC HL
        INC HL
        XOR A
        LD (DE), A
        INC DE
        LD (DE), A
        INC DE
        POP BC
        DEC B
        JP NZ, tsb_copy_v

        PUSH IX
        POP HL
        LD BC, 20
        ADD HL, BC
        PUSH HL
        LD DE, 48
        ADD HL, DE
        EX DE, HL
        POP HL
        LD BC, 6
        LDIR

        PUSH IX
        POP HL
        LD BC, 44               ; 20 + 4 * 6 = SRC[4]
        ADD HL, BC
        PUSH HL
        LD BC, 74               ; 20 + 9 * 6 = SRC[9]
        PUSH IX
        POP DE
        EX DE, HL
        ADD HL, BC
        EX DE, HL
        POP HL
        LD BC, 6
        LDIR

        LD A, 1
        LD (MUSIC_ACCENT_REQ), A
        RET

Update_Single_Vessel:
        LD A, (IX+10)
        CALL SignExtend_A_DE
        LD L, (IX+4)
        LD H, (IX+5)
        ADD HL, DE
        LD (IX+4), L
        LD (IX+5), H

        LD A, (IX+11)
        CALL SignExtend_A_DE
        LD L, (IX+6)
        LD H, (IX+7)
        ADD HL, DE
        LD (IX+6), L
        LD (IX+7), H

        LD A, (IX+12)
        CALL SignExtend_A_DE
        LD L, (IX+8)
        LD H, (IX+9)
        ADD HL, DE
        LD (IX+8), L
        LD (IX+9), H

        LD A, (IX+2)
        INC A
        LD (IX+2), A
        CP (IX+3)
        JR C, usv_same_stage

        LD (IX+2), 0
        LD A, (IX+0)
        INC A
        LD (IX+0), A

        CP STAGE_MORPH
        JR NZ, usv_chk_form
        LD (IX+3), 36
        LD (IX+12), 1
        RET

usv_chk_form:
        CP STAGE_FORM
        JR NZ, usv_chk_flight
        LD (IX+3), 18
        LD (IX+12), 2
        RET

usv_chk_flight:
        CP STAGE_FLIGHT
        JR NZ, usv_chk_depart
        CALL Next_Random
        AND 0x3F
        ADD A, 60
        LD (IX+3), A
        CALL Next_Random
        AND 0x03
        SUB 2
        LD (IX+12), A
        RET

usv_chk_depart:
        CP STAGE_DEPART
        JR NZ, usv_despawn
        LD (IX+3), 48
        CALL Next_Random
        BIT 0, A
        JR Z, usv_dep_fwd
        LD (IX+12), 0xF9        ; -7: fly swiftly past camera
        RET
usv_dep_fwd:
        LD (IX+12), 8
        RET

usv_despawn:
        LD (IX+0), STAGE_IDLE
        RET

usv_same_stage:
        LD A, (IX+0)
        CP STAGE_FLIGHT
        JR Z, usv_flight_motion
        CP STAGE_DEPART
        JR Z, usv_flight_motion
        CP STAGE_FORM
        JR Z, usv_form_motion
        RET

usv_form_motion:
        LD A, (IX+13)
        ADD A, 2
        LD (IX+13), A
        LD A, (IX+15)
        ADD A, (IX+16)
        LD (IX+15), A
        RET

usv_flight_motion:
        LD A, (IX+13)
        ADD A, (IX+17)
        LD (IX+13), A

        LD A, (IX+15)
        ADD A, (IX+16)
        LD (IX+15), A

        LD A, (IX+2)
        ADD A, A
        ADD A, A
        CALL Sin8
        SRA A
        SRA A
        SRA A
        LD (IX+14), A

        LD L, (IX+8)
        LD H, (IX+9)
        LD A, (IX+0)
        CP STAGE_DEPART
        JR Z, usv_chk_dep_bounds

        LD DE, 52
        OR A
        SBC HL, DE
        JR NC, usv_chk_far4
        LD (IX+12), 3
        RET
usv_chk_far4:
        LD L, (IX+8)
        LD H, (IX+9)
        LD DE, 320
        OR A
        SBC HL, DE
        RET C
        LD (IX+12), 0xFE        ; -2
        RET

usv_chk_dep_bounds:
        LD DE, Z_RING_DESPAWN
        OR A
        SBC HL, DE
        JP M, usv_despawn
        LD L, (IX+8)
        LD H, (IX+9)
        LD DE, Z_FAR_LIMIT
        OR A
        SBC HL, DE
        RET C
        LD (IX+0), STAGE_IDLE
        RET

SignExtend_A_DE:
        LD E, A
        RLCA
        SBC A, A
        LD D, A
        RET

Render_Vessels:
        LD IX, VESSEL_ARRAY
        LD B, NUM_VESSELS
rv_loop:
        PUSH BC
        PUSH IX
        LD A, (IX+0)
        OR A
        CALL NZ, Render_Single_Vessel
        POP IX
        LD DE, VESSEL_STRIDE
        ADD IX, DE
        POP BC
        DJNZ rv_loop
        RET

Render_Single_Vessel:
        LD L, (IX+4)
        LD H, (IX+5)
        LD DE, (CAM_X)
        OR A
        SBC HL, DE
        LD (RV_WCX), HL

        LD L, (IX+6)
        LD H, (IX+7)
        LD DE, (CAM_Y)
        OR A
        SBC HL, DE
        LD (RV_WCY), HL

        LD L, (IX+8)
        LD H, (IX+9)
        LD (RV_WCZ), HL

        LD A, (IX+0)
        CP STAGE_SEPARATE
        JR NZ, rsv_not_s1
        LD A, (IX+2)
        ADD A, A
        JR rsv_got_t
rsv_not_s1:
        CP STAGE_MORPH
        JR NZ, rsv_full_t
        LD A, (IX+2)
        LD C, A
        ADD A, A
        ADD A, A
        ADD A, C
        ADD A, 48
        JR NC, rsv_got_t
        LD A, 255
        JR rsv_got_t
rsv_full_t:
        LD A, 255
rsv_got_t:
        LD (RV_MORPH_T), A

        LD A, (IX+13)
        CALL Sin8_HL
        LD (RV_SYAW), HL
        LD A, (IX+13)
        CALL Cos8_HL
        LD (RV_CYAW), HL

        LD A, (IX+14)
        CALL Sin8_HL
        LD (RV_SPITCH), HL
        LD A, (IX+14)
        CALL Cos8_HL
        LD (RV_CPITCH), HL

        LD A, (IX+15)
        CALL Sin8_HL
        LD (RV_SROLL), HL
        LD A, (IX+15)
        CALL Cos8_HL
        LD (RV_CROLL), HL

        LD A, (IX+1)
        LD L, A
        LD H, 0
        ADD HL, HL
        LD D, H
        LD E, L
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        OR A
        SBC HL, DE
        LD DE, VESSEL_BLUEPRINTS
        ADD HL, DE
        LD (RV_BP_PTR), HL

        PUSH IX
        POP HL
        LD DE, 20
        ADD HL, DE
        LD (RV_SRC_PTR), HL

        LD IY, VESSEL_WBUF
        LD B, VESSEL_VERTS
rsv_v_loop:
        PUSH BC

        LD HL, (RV_BP_PTR)
        LD A, (HL)
        INC HL
        CALL Scale_BP_Coord
        LD (RV_DX), DE
        LD A, (HL)
        INC HL
        CALL Scale_BP_Coord
        LD (RV_DY), DE
        LD A, (HL)
        INC HL
        CALL Scale_BP_Coord
        LD (RV_DZ), DE
        LD (RV_BP_PTR), HL

        LD HL, (RV_SRC_PTR)
        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        PUSH HL
        LD HL, (RV_DX)
        CALL Lerp_16_By_T
        LD (RV_LX), HL
        POP HL

        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        PUSH HL
        LD HL, (RV_DY)
        CALL Lerp_16_By_T
        LD (RV_LY), HL
        POP HL

        LD E, (HL)
        INC HL
        LD D, (HL)
        INC HL
        LD (RV_SRC_PTR), HL
        LD HL, (RV_DZ)
        CALL Lerp_16_By_T
        LD (RV_LZ), HL

        LD A, (IX+0)
        CP STAGE_SEPARATE
        JR Z, rsv_skip_rot

        LD HL, (RV_LX)
        LD DE, (RV_LY)
        LD BC, (RV_CROLL)
        LD (ROT_COS), BC
        LD BC, (RV_SROLL)
        LD (ROT_SIN), BC
        CALL Rotate_2D_Pair
        LD (RV_LX), HL
        LD (RV_LY), DE

        LD HL, (RV_LY)
        LD DE, (RV_LZ)
        LD BC, (RV_CPITCH)
        LD (ROT_COS), BC
        LD BC, (RV_SPITCH)
        LD (ROT_SIN), BC
        CALL Rotate_2D_Pair
        LD (RV_LY), HL
        LD (RV_LZ), DE

        LD HL, (RV_LX)
        LD DE, (RV_LZ)
        LD BC, (RV_CYAW)
        LD (ROT_COS), BC
        LD BC, (RV_SYAW)
        LD (ROT_SIN), BC
        CALL Rotate_2D_Pair
        LD (RV_LX), HL
        LD (RV_LZ), DE

rsv_skip_rot:
        LD HL, (RV_LX)
        LD DE, (RV_WCX)
        ADD HL, DE
        LD (IY+0), L
        LD (IY+1), H

        LD HL, (RV_LY)
        LD DE, (RV_WCY)
        ADD HL, DE
        LD (IY+2), L
        LD (IY+3), H

        LD HL, (RV_LZ)
        LD DE, (RV_WCZ)
        ADD HL, DE
        LD (IY+4), L
        LD (IY+5), H

        LD DE, 6
        ADD IY, DE
        POP BC
        DEC B
        JP NZ, rsv_v_loop

        ; Draw wireframe edges according to breakaway stage
        LD A, (IX+0)
        CP STAGE_SEPARATE
        JR NZ, rsv_chk_morph
        LD IY, VESSEL_WBUF
        LD A, (IX+19)
        JP Draw_Ring_Cross_Section

rsv_chk_morph:
        CP STAGE_MORPH
        JR NZ, rsv_draw_craft
        LD A, (RV_MORPH_T)
        CP 140
        JR NC, rsv_draw_craft
        PUSH IX
        LD IY, VESSEL_WBUF
        LD A, (IX+19)
        CALL Draw_Ring_Cross_Section
        POP IX

rsv_draw_craft:
        LD A, (IX+1)
        CP 5
        JR C, rsv_type_ok
        XOR A
rsv_type_ok:
        LD L, A
        LD H, 0
        ADD HL, HL
        LD DE, VESSEL_EDGE_PTRS
        ADD HL, DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        EX DE, HL
        LD IY, VESSEL_WBUF
rsv_edge_loop:
        LD A, (HL)
        CP 0xFF
        RET Z
        INC HL
        LD B, A
        LD C, (HL)
        INC HL
        PUSH HL
        PUSH IY
        CALL Load_Vertex_Pair_From_IY
        CALL Draw_3D_Edge
        POP IY
        POP HL
        JR rsv_edge_loop

; Scale signed 8-bit A by (IX+18)/64 -> DE (preserves HL)
Scale_BP_Coord:
        PUSH HL
        LD L, A
        RLCA
        SBC A, A
        LD H, A
        LD B, H
        LD C, L
        LD A, (IX+18)
        LD E, A
        LD D, 0
        CALL Mul16x16_S32
        ADD HL, HL
        RL E
        ADD HL, HL
        RL E
        LD D, E
        LD E, H
        POP HL
        RET

; LERP DE (src) -> HL (dst) by RV_MORPH_T (0..255) -> HL
Lerp_16_By_T:
        LD A, (RV_MORPH_T)
        OR A
        JR NZ, l16_not0
        EX DE, HL
        RET
l16_not0:
        CP 255
        RET Z
        PUSH DE
        OR A
        SBC HL, DE
        LD B, H
        LD C, L
        LD E, A
        LD D, 0
        CALL Mul16x16_S32
        LD L, H
        LD H, E
        POP DE
        ADD HL, DE
        RET

; Rotate 2D pair (HL=u, DE=v) by (ROT_COS, ROT_SIN) -> HL=u', DE=v'
Rotate_2D_Pair:
        LD (ROT_U), HL
        LD (ROT_V), DE

        LD B, H
        LD C, L
        LD DE, (ROT_COS)
        CALL Mul16x16_S32
        LD (ROT_TMP_LO), HL
        LD (ROT_TMP_HI), DE

        LD BC, (ROT_V)
        LD DE, (ROT_SIN)
        CALL Mul16x16_S32
        PUSH HL
        PUSH DE
        LD HL, (ROT_TMP_LO)
        POP BC
        POP DE
        OR A
        SBC HL, DE
        PUSH HL
        LD HL, (ROT_TMP_HI)
        SBC HL, BC
        EX DE, HL
        POP HL
        ADD HL, HL
        RL E
        LD L, H
        LD H, E
        PUSH HL                 ; Save u'

        LD BC, (ROT_U)
        LD DE, (ROT_SIN)
        CALL Mul16x16_S32
        LD (ROT_TMP_LO), HL
        LD (ROT_TMP_HI), DE

        LD BC, (ROT_V)
        LD DE, (ROT_COS)
        CALL Mul16x16_S32
        LD BC, (ROT_TMP_LO)
        ADD HL, BC
        EX DE, HL
        LD BC, (ROT_TMP_HI)
        ADC HL, BC
        EX DE, HL
        ADD HL, HL
        RL E
        LD L, H
        LD H, E
        EX DE, HL               ; DE = v'
        POP HL                  ; HL = u'
        RET

; ------------------------------------------------------------------------------
; GEOMETRY TABLES & SCREEN LOOKUP TABLES
; ------------------------------------------------------------------------------

SIN_TAB:
        DB   0,   3,   6,   9,  12,  16,  19,  22,  25,  28,  31,  34,  37,  40,  43,  46
        DB  49,  51,  54,  57,  60,  63,  65,  68,  71,  73,  76,  78,  81,  83,  85,  88
        DB  90,  92,  94,  96,  98, 100, 102, 104, 106, 107, 109, 111, 112, 113, 115, 116
        DB 117, 119, 120, 121, 122, 122, 123, 124, 125, 125, 126, 126, 126, 127, 127, 127
        DB 127, 127, 127, 127, 126, 126, 126, 125, 125, 124, 123, 122, 122, 121, 120, 119
        DB 117, 116, 115, 113, 112, 111, 109, 107, 106, 104, 102, 100,  98,  96,  94,  92
        DB  90,  88,  85,  83,  81,  78,  76,  73,  71,  68,  65,  63,  60,  57,  54,  51
        DB  49,  46,  43,  40,  37,  34,  31,  28,  25,  22,  19,  16,  12,   9,   6,   3
        DB   0,  -3,  -6,  -9, -12, -16, -19, -22, -25, -28, -31, -34, -37, -40, -43, -46
        DB -49, -51, -54, -57, -60, -63, -65, -68, -71, -73, -76, -78, -81, -83, -85, -88
        DB -90, -92, -94, -96, -98,-100,-102,-104,-106,-107,-109,-111,-112,-113,-115,-116
        DB -117,-119,-120,-121,-122,-122,-123,-124,-125,-125,-126,-126,-126,-127,-127,-127
        DB -127,-127,-127,-127,-126,-126,-126,-125,-125,-124,-123,-122,-122,-121,-120,-119
        DB -117,-116,-115,-113,-112,-111,-109,-107,-106,-104,-102,-100, -98, -96, -94, -92
        DB -90, -88, -85, -83, -81, -78, -76, -73, -71, -68, -65, -63, -60, -57, -54, -51
        DB -49, -46, -43, -40, -37, -34, -31, -28, -25, -22, -19, -16, -12,  -9,  -6,  -3

SCR_Y_LO:
Y_IDX   DEFL 0
        REPT 192
        DB ((Y_IDX >> 3) & 7) << 5
Y_IDX   DEFL Y_IDX + 1
        ENDM

SCR_Y_HI:
Y_IDX   DEFL 0
        REPT 192
        DB 0x40 + (((Y_IDX >> 6) & 3) << 3) + (Y_IDX & 7)
Y_IDX   DEFL Y_IDX + 1
        ENDM

RING_SHAPES_TAB:
        ; 0: Nested Square Frame
        DB 32,128, 96,128, 160,128, 224,128, 32,74, 96,74, 160,74, 224,74
        ; 1: Octagon
        DB 0,128, 32,128, 64,128, 96,128, 128,128, 160,128, 192,128, 224,128
        ; 2: Hexagon + Inner Bridge
        DB 0,128, 43,128, 85,128, 128,128, 171,128, 213,128, 0,54, 128,54
        ; 3: Delta / Nested Triangle Portal
        DB 192,132, 21,132, 107,132, 64,74, 149,74, 235,74, 192,88, 64,128
        ; 4: Rectangular Tech Grid
        DB 24,136, 104,136, 152,136, 232,136, 12,86, 116,86, 140,86, 244,86
        ; 5: Irregular Asymmetric Polygon
        DB 0,128, 30,116, 68,136, 98,108, 130,128, 162,118, 196,138, 228,112
        ; 6: Serrated Gear Conduit
        DB 0,136, 32,86, 64,136, 96,86, 128,136, 160,86, 192,136, 224,86
        ; 7: Double-Diamond Lattice
        DB 0,136, 64,136, 128,136, 192,136, 32,78, 96,78, 160,78, 224,78

RING_EDGE_PTRS:
        DW RE_SHAPE0, RE_SHAPE1, RE_SHAPE2, RE_SHAPE3
        DW RE_SHAPE4, RE_SHAPE5, RE_SHAPE6, RE_SHAPE7

RE_SHAPE0: DB 0,1, 1,2, 2,3, 3,0, 4,5, 5,6, 6,7, 7,4, 0,4, 1,5, 2,6, 3,7, 0xFF
RE_SHAPE1: DB 0,1, 1,2, 2,3, 3,4, 4,5, 5,6, 6,7, 7,0, 0xFF
RE_SHAPE2: DB 0,1, 1,2, 2,3, 3,4, 4,5, 5,0, 0,6, 6,7, 7,3, 0xFF
RE_SHAPE3: DB 0,1, 1,2, 2,0, 3,4, 4,5, 5,3, 0,3, 1,4, 2,5, 0xFF
RE_SHAPE4: DB 0,1, 1,2, 2,3, 3,0, 4,5, 5,6, 6,7, 7,4, 0,4, 3,7, 1,5, 2,6, 0xFF
RE_SHAPE5: DB 0,1, 1,2, 2,3, 3,4, 4,5, 5,6, 6,7, 7,0, 0xFF
RE_SHAPE6: DB 0,1, 1,2, 2,3, 3,4, 4,5, 5,6, 6,7, 7,0, 0,2, 4,6, 0xFF
RE_SHAPE7: DB 0,1, 1,2, 2,3, 3,0, 4,5, 5,6, 6,7, 7,4, 0,4, 1,5, 2,6, 3,7, 0xFF

VESSEL_BLUEPRINTS:
        ; 0: Long Narrow Interceptor
        DB   0,  0, 56,   0,-10, 12, -46,  6,-26,  46,  6,-26, -14, -4, -6
        DB  14, -4, -6,   0,-22,-34,   0,  4,-38, -18,  2,-36,  18,  2,-36
        ; 1: Angular Delta-Wing Fighter
        DB   0,  2, 48,   0,-12,  8, -54,  8,-28,  54,  8,-28, -20,  0, 10
        DB  20,  0, 10,   0,-26,-26,   0,  8,-32, -16, 10,-32,  16, 10,-32
        ; 2: Symmetrical Geometric Cruiser
        DB   0,  0, 52,   0,-14, 20, -44,  0, -4,  44,  0, -4, -22, 10,-16
        DB  22, 10,-16,   0,-18,-28,   0, 12,-44, -36, -6,-34,  36, -6,-34
        ; 3: Skeletal Triangular Tron Craft
        DB   0,-18, 46,   0, 14, 18, -50, 16,-22,  50, 16,-22, -26,-16,-14
        DB  26,-16,-14,   0,-32,-28,   0,  8,-42, -18, 16,-40,  18, 16,-40
        ; 4: Elongated Multi-Section Transport
        DB -14,  0, 56,  14,  0, 56, -42, 10,-10,  42, 10,-10, -18,-12, 12
        DB  18,-12, 12,   0,-20,-30,   0, 12,-46, -24,  8,-42,  24,  8,-42

VESSEL_EDGE_PTRS:
        DW VE_CRAFT0, VE_CRAFT1, VE_CRAFT2, VE_CRAFT3, VE_CRAFT4

VE_CRAFT0: DB 0,1, 0,4, 0,5, 1,6, 4,5, 4,2, 5,3, 2,8, 3,9, 8,7, 9,7, 6,7, 1,4, 1,5, 0xFF
VE_CRAFT1: DB 0,1, 0,4, 0,5, 4,2, 5,3, 2,8, 3,9, 8,7, 9,7, 1,6, 6,7, 0,2, 0,3, 4,5, 0xFF
VE_CRAFT2: DB 0,1, 1,6, 6,7, 0,4, 0,5, 4,5, 2,8, 3,9, 4,2, 5,3, 8,7, 9,7, 1,8, 1,9, 0xFF
VE_CRAFT3: DB 0,1, 0,4, 0,5, 4,5, 4,2, 5,3, 1,2, 1,3, 2,8, 3,9, 8,7, 9,7, 6,4, 6,5, 0xFF
VE_CRAFT4: DB 0,4, 1,5, 4,5, 0,1, 4,2, 5,3, 2,8, 3,9, 8,7, 9,7, 4,6, 5,6, 6,7, 2,3, 0xFF

FONT_DATA:
        DB 0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00 ; ' ' (32)
        DS 120, 0                                 ; 33..47 unused
        DB 0x3C,0x66,0x6E,0x76,0x66,0x66,0x3C,0x00 ; '0'
        DB 0x18,0x38,0x18,0x18,0x18,0x18,0x7E,0x00 ; '1'
        DB 0x3C,0x66,0x06,0x1C,0x30,0x60,0x7E,0x00 ; '2'
        DB 0x3C,0x66,0x06,0x1C,0x06,0x66,0x3C,0x00 ; '3'
        DB 0x0C,0x1C,0x3C,0x6C,0x7E,0x0C,0x0C,0x00 ; '4'
        DB 0x7E,0x60,0x7C,0x06,0x06,0x66,0x3C,0x00 ; '5'
        DB 0x3C,0x60,0x7C,0x66,0x66,0x66,0x3C,0x00 ; '6'
        DB 0x7E,0x06,0x0C,0x18,0x30,0x30,0x30,0x00 ; '7'
        DB 0x3C,0x66,0x66,0x3C,0x66,0x66,0x3C,0x00 ; '8'
        DB 0x3C,0x66,0x66,0x3E,0x06,0x0C,0x38,0x00 ; '9'
        DS 56, 0                                  ; 58..64 unused
        DB 0x3C,0x66,0x66,0x7E,0x66,0x66,0x66,0x00 ; 'A'
        DB 0x7C,0x66,0x66,0x7C,0x66,0x66,0x7C,0x00 ; 'B'
        DB 0x3C,0x66,0x60,0x60,0x60,0x66,0x3C,0x00 ; 'C'
        DB 0x78,0x6C,0x66,0x66,0x66,0x6C,0x78,0x00 ; 'D'
        DB 0x7E,0x60,0x60,0x7C,0x60,0x60,0x7E,0x00 ; 'E'
        DB 0x7E,0x60,0x60,0x7C,0x60,0x60,0x60,0x00 ; 'F'
        DB 0x3C,0x66,0x60,0x6E,0x66,0x66,0x3E,0x00 ; 'G'
        DB 0x66,0x66,0x66,0x7E,0x66,0x66,0x66,0x00 ; 'H'
        DB 0x3C,0x18,0x18,0x18,0x18,0x18,0x3C,0x00 ; 'I'
        DB 0x1E,0x0C,0x0C,0x0C,0x6C,0x6C,0x38,0x00 ; 'J'
        DB 0x66,0x6C,0x78,0x70,0x78,0x6C,0x66,0x00 ; 'K'
        DB 0x60,0x60,0x60,0x60,0x60,0x60,0x7E,0x00 ; 'L'
        DB 0x63,0x77,0x7F,0x6B,0x63,0x63,0x63,0x00 ; 'M'
        DB 0x66,0x76,0x7E,0x7E,0x6E,0x66,0x66,0x00 ; 'N'
        DB 0x3C,0x66,0x66,0x66,0x66,0x66,0x3C,0x00 ; 'O'
        DB 0x7C,0x66,0x66,0x7C,0x60,0x60,0x60,0x00 ; 'P'
        DB 0x3C,0x66,0x66,0x66,0x6A,0x6C,0x36,0x00 ; 'Q'
        DB 0x7C,0x66,0x66,0x7C,0x6C,0x66,0x66,0x00 ; 'R'
        DB 0x3C,0x66,0x60,0x3C,0x06,0x66,0x3C,0x00 ; 'S'
        DB 0x7E,0x18,0x18,0x18,0x18,0x18,0x18,0x00 ; 'T'
        DB 0x66,0x66,0x66,0x66,0x66,0x66,0x3C,0x00 ; 'U'
        DB 0x66,0x66,0x66,0x66,0x66,0x3C,0x18,0x00 ; 'V'
        DB 0x63,0x63,0x63,0x6B,0x7F,0x77,0x63,0x00 ; 'W'
        DB 0x66,0x66,0x3C,0x18,0x3C,0x66,0x66,0x00 ; 'X'
        DB 0x66,0x66,0x66,0x3C,0x18,0x18,0x18,0x00 ; 'Y'
        DB 0x7E,0x06,0x0C,0x18,0x30,0x60,0x7E,0x00 ; 'Z'

; ------------------------------------------------------------------------------
; INCLUDE AY-3-8912 MUSIC PLAYER & SOUNDTRACK DATA
; ------------------------------------------------------------------------------
        INCLUDE "wireframe_music.asm"

PROGRAM_END:

; ------------------------------------------------------------------------------
; UNINITIALIZED WORKING RAM BUFFERS (Placed cleanly above PROGRAM_END in Bank 2)
; ------------------------------------------------------------------------------
VAR_BASE        EQU PROGRAM_END

PORT7FFD_VAL    EQU VAR_BASE + 0
DRAW_SCR_MASK   EQU VAR_BASE + 1
SAVED_SP        EQU VAR_BASE + 2
FRAME_CNT_LO    EQU VAR_BASE + 4
FRAME_CNT_HI    EQU VAR_BASE + 5
PRNG_SEED       EQU VAR_BASE + 6
TXT_DBL_H       EQU VAR_BASE + 8

LINE_X0         EQU VAR_BASE + 10
LINE_Y0         EQU VAR_BASE + 12
LINE_X1         EQU VAR_BASE + 14
LINE_Y1         EQU VAR_BASE + 16
CLIP2D_DEN      EQU VAR_BASE + 18

EDGE_X0         EQU VAR_BASE + 20
EDGE_Y0         EQU VAR_BASE + 22
EDGE_Z0         EQU VAR_BASE + 24
EDGE_X1         EQU VAR_BASE + 26
EDGE_Y1         EQU VAR_BASE + 28
EDGE_Z1         EQU VAR_BASE + 30
CLIP3D_NUM      EQU VAR_BASE + 32
CLIP3D_DEN      EQU VAR_BASE + 34

CAM_X           EQU VAR_BASE + 36
CAM_Y           EQU VAR_BASE + 38
GEN_RING_Z      EQU VAR_BASE + 40
TUN_PHASE_X     EQU VAR_BASE + 42
TUN_PHASE_Y     EQU VAR_BASE + 43
TUN_TWIST_ACC   EQU VAR_BASE + 44
TUN_TWIST_WAVE  EQU VAR_BASE + 45
TUN_SHAPE_CUR   EQU VAR_BASE + 46
TUN_SECTION_CNT EQU VAR_BASE + 47
TUN_SPEED       EQU VAR_BASE + 48
TUN_BASE_RAD    EQU VAR_BASE + 49

BRV_CX          EQU VAR_BASE + 50
BRV_CY          EQU VAR_BASE + 52
BRV_Z           EQU VAR_BASE + 54
BRV_ANG         EQU VAR_BASE + 56
BRV_RAD         EQU VAR_BASE + 57
RT_PREV_BUF     EQU VAR_BASE + 58
RT_CURR_BUF     EQU VAR_BASE + 60
RT_RING_IDX     EQU VAR_BASE + 62

VESSEL_SPAWN_TMR EQU VAR_BASE + 63
TSB_RX          EQU VAR_BASE + 64
TSB_RY          EQU VAR_BASE + 66

RV_WCX          EQU VAR_BASE + 68
RV_WCY          EQU VAR_BASE + 70
RV_WCZ          EQU VAR_BASE + 72
RV_MORPH_T      EQU VAR_BASE + 74
RV_SYAW         EQU VAR_BASE + 76
RV_CYAW         EQU VAR_BASE + 78
RV_SPITCH       EQU VAR_BASE + 80
RV_CPITCH       EQU VAR_BASE + 82
RV_SROLL        EQU VAR_BASE + 84
RV_CROLL        EQU VAR_BASE + 86
RV_BP_PTR       EQU VAR_BASE + 88
RV_SRC_PTR      EQU VAR_BASE + 90
RV_DX           EQU VAR_BASE + 92
RV_DY           EQU VAR_BASE + 94
RV_DZ           EQU VAR_BASE + 96
RV_LX           EQU VAR_BASE + 98
RV_LY           EQU VAR_BASE + 100
RV_LZ           EQU VAR_BASE + 102
ROT_COS         EQU VAR_BASE + 104
ROT_SIN         EQU VAR_BASE + 106
ROT_U           EQU VAR_BASE + 108
ROT_V           EQU VAR_BASE + 110
ROT_TMP_LO      EQU VAR_BASE + 112
ROT_TMP_HI      EQU VAR_BASE + 114

; Large Buffers
RING_ARRAY      EQU VAR_BASE + 128
RING_BUF_A      EQU RING_ARRAY + NUM_RINGS * RING_STRIDE
RING_BUF_B      EQU RING_BUF_A + RING_VERTS * 6
VESSEL_ARRAY    EQU RING_BUF_B + RING_VERTS * 6
VESSEL_WBUF     EQU VESSEL_ARRAY + NUM_VESSELS * VESSEL_STRIDE

; Music Player RAM Variables
MUSIC_VARS_BASE EQU VESSEL_WBUF + VESSEL_VERTS * 6
MUSIC_TICK      EQU MUSIC_VARS_BASE + 0
MUSIC_STEP      EQU MUSIC_VARS_BASE + 1
MUSIC_ORDER_IDX EQU MUSIC_VARS_BASE + 2
MUSIC_VOL_A     EQU MUSIC_VARS_BASE + 3
MUSIC_VOL_B     EQU MUSIC_VARS_BASE + 4
MUSIC_VOL_C     EQU MUSIC_VARS_BASE + 5
MUSIC_MIXER     EQU MUSIC_VARS_BASE + 6
MUSIC_ACCENT_REQ EQU MUSIC_VARS_BASE + 7
MUSIC_ACCENT_TMR EQU MUSIC_VARS_BASE + 8
MUSIC_ACCENT_PER EQU MUSIC_VARS_BASE + 9

STACK_TOP       EQU 0xBFFE

        END MAIN_ENTRY
