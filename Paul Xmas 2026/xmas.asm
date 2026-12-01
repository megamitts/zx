; ============================================
; Snowman with Falling Snow and Jingle Bells
; For ZX Spectrum 128K
; ============================================
; Assemble with pasmo:
;   pasmo --tapbas snowman.asm snowman.tap
;   (or: pasmo --tap snowman.asm snowman.tap -> LOAD "" CODE : RANDOMIZE USR 32768)
; Assemble with z80asm:
;   z80asm snowman.asm -o snowman.bin

        ORG     32768

; Constants
SCREEN:     EQU 16384
ATTR_MEM:   EQU 22528
AY_REG:     EQU 0xFFFD
AY_DATA:    EQU 0xBFFD

; Snowman positions
HEAD_CX:    EQU 128
HEAD_CY:    EQU 80
HEAD_R:     EQU 12
BODY_CX:    EQU 128
BODY_CY:    EQU 108
BODY_R:     EQU 18
BASE_CX:    EQU 128
BASE_CY:    EQU 145
BASE_R:     EQU 25

; Snow
NUM_FLAKES: EQU 50
PILE_STOP:  EQU 170

; ============================================
; Main program
; ============================================
start:
        di
        ld      sp, 0xFF00

        xor     a
        out     (0xFE), a       ; black border

        call    clear_screen
        call    draw_rainbow_text
        call    draw_snowman
        call    init_snow
        call    init_ay

        ld      hl, music_data
        ld      (music_ptr), hl
        xor     a
        ld      (music_timer), a
        ld      a, 1
        ld      (snow_active), a

        ei

main_loop:
        halt

        call    update_music
        call    update_snow
        call    check_pile_stop

        jp      main_loop

; ============================================
; Clear screen
; ============================================
clear_screen:
        ld      hl, SCREEN
        ld      de, SCREEN + 1
        ld      bc, 6143
        ld      (hl), 0
        ldir

        ld      hl, ATTR_MEM
        ld      de, ATTR_MEM + 1
        ld      bc, 767
        ld      (hl), 0x47      ; bright white ink on black paper
        ldir
        ret

; ============================================
; Draw rainbow text "MERRYCHRISTMAS"
; ============================================
draw_rainbow_text:
        xor     a
        ld      (char_count), a

draw_char_loop:
        ld      a, (char_count)
        cp      14
        ret     z

        ld      e, a
        ld      d, 0

        ld      hl, rainbow_x
        add     hl, de
        ld      b, (hl)         ; B = x

        ld      hl, rainbow_y
        add     hl, de
        ld      c, (hl)         ; C = y

        ld      hl, rainbow_colors
        add     hl, de
        ld      a, (hl)
        or      0x40            ; bright ink on black paper
        push    af

        ld      hl, rainbow_text
        add     hl, de
        ld      a, (hl)         ; A = ASCII character

        ld      d, b            ; D = x
        ld      e, c            ; E = y
        pop     bc              ; B = attribute
        call    draw_character

        ld      hl, char_count
        inc     (hl)
        jr      draw_char_loop

; A = ASCII char, D = x, E = y, B = attribute
draw_character:
        push    af
        push    bc
        push    de
        push    hl

        ; Color the 4 attribute cells touched by the 8x8 glyph
        ld      c, b
        call    set_attr        ; (x, y)
        ld      a, d
        add     a, 7
        ld      d, a
        call    set_attr        ; (x+7, y)
        ld      a, e
        add     a, 7
        ld      e, a
        call    set_attr        ; (x+7, y+7)
        ld      a, d
        sub     7
        ld      d, a
        call    set_attr        ; (x, y+7)
        ld      a, e
        sub     7
        ld      e, a            ; restore D, E

        ; Look up character in char_bitmaps table: (char, 8 bytes...)
        ld      hl, (char_search_tmp) ; dummy; reload A from stack below
        pop     hl
        pop     de
        pop     bc
        pop     af
        push    af
        push    bc
        push    de
        push    hl

        ld      b, a
        ld      hl, char_bitmaps
find_char_loop:
        ld      a, (hl)
        or      a
        jr      z, char_draw_exit
        inc     hl
        cp      b
        jr      z, char_found
        push    de
        ld      de, 8
        add     hl, de
        pop     de
        jr      find_char_loop

char_found:
        ld      b, 8
char_row_loop:
        push    bc
        push    de

        ld      a, (hl)
        inc     hl

        ld      b, a
        ld      c, 8
char_pixel_loop:
        rlc     b
        jr      nc, no_pixel
        call    plot_pixel
no_pixel:
        inc     d
        dec     c
        jr      nz, char_pixel_loop

        pop     de
        inc     e
        pop     bc
        djnz    char_row_loop

char_draw_exit:
        pop     hl
        pop     de
        pop     bc
        pop     af
        ret

; ============================================
; Screen & attribute helpers
; ============================================
; Input: D = x (0..255), E = y (0..191)
; Output: HL = screen address, A = bitmask (1 << (7 - (x & 7)))
calc_pixel_addr:
        ld      a, e
        and     0xC0
        rrca
        rrca
        rrca
        or      0x40
        ld      h, a

        ld      a, e
        and     0x07
        or      h
        ld      h, a

        ld      a, e
        and     0x38
        rlca
        rlca
        ld      l, a

        ld      a, d
        rrca
        rrca
        rrca
        and     0x1F
        or      l
        ld      l, a

        ld      a, d
        and     0x07
        ld      b, a
        ld      a, 0x80
        ret     z
shift_loop:
        rrca
        djnz    shift_loop
        ret

plot_pixel:
        push    af
        push    bc
        push    hl
        call    calc_pixel_addr
        or      (hl)
        ld      (hl), a
        pop     hl
        pop     bc
        pop     af
        ret

unplot_pixel:
        push    af
        push    bc
        push    hl
        call    calc_pixel_addr
        cpl
        and     (hl)
        ld      (hl), a
        pop     hl
        pop     bc
        pop     af
        ret

; Returns Z=1 if pixel is clear, Z=0 if set
test_pixel:
        push    bc
        push    hl
        call    calc_pixel_addr
        and     (hl)
        pop     hl
        pop     bc
        ret

; D = x (0..255), E = y (0..191), C = attribute
set_attr:
        push    af
        push    de
        push    hl

        ld      a, e
        and     0xF8
        ld      l, a
        ld      h, 0
        add     hl, hl          ; * 16
        add     hl, hl          ; * 32

        ld      a, d
        rrca
        rrca
        rrca
        and     0x1F
        or      l
        ld      l, a

        ld      de, ATTR_MEM
        add     hl, de
        ld      (hl), c

        pop     hl
        pop     de
        pop     af
        ret

; ============================================
; Draw snowman
; ============================================
draw_snowman:
        ; Base circle
        ld      d, BASE_CX
        ld      e, BASE_CY
        ld      c, BASE_R
        call    draw_filled_circle

        ; Body circle
        ld      d, BODY_CX
        ld      e, BODY_CY
        ld      c, BODY_R
        call    draw_filled_circle

        ; Head circle
        ld      d, HEAD_CX
        ld      e, HEAD_CY
        ld      c, HEAD_R
        call    draw_filled_circle

        ; Eyes (black 2x2)
        ld      d, HEAD_CX - 4
        ld      e, HEAD_CY - 3
        call    draw_2x2_black

        ld      d, HEAD_CX + 3
        ld      e, HEAD_CY - 3
        call    draw_2x2_black

        ; Nose (black carrot)
        ld      d, HEAD_CX
        ld      e, HEAD_CY
        call    draw_nose

        ; 3 buttons (black 2x2)
        ld      d, BODY_CX - 1
        ld      e, BODY_CY - 6
        ld      b, 3
button_loop:
        push    bc
        call    draw_2x2_black
        ld      a, e
        add     a, 6
        ld      e, a
        pop     bc
        djnz    button_loop

        ret

; D = cx, E = cy, C = radius
draw_filled_circle:
        ld      a, d
        ld      (circle_cx), a
        ld      a, e
        ld      (circle_cy), a
        ld      a, c
        ld      (circle_r), a

        ld      b, c
        call    multiply        ; HL = r * r
        ld      (circle_r2), hl

        xor     a               ; dy = 0
circle_dy_loop:
        ld      (circle_dy), a
        ld      b, a
        ld      c, a
        call    multiply        ; HL = dy * dy
        ex      de, hl
        ld      hl, (circle_r2)
        or      a
        sbc     hl, de          ; HL = r^2 - dy^2
        jr      c, circle_done

        ld      b, h
        ld      c, l
        call    isqrt           ; A = dx

        ld      b, a
        add     a, a
        inc     a
        ld      c, a            ; C = width = 2*dx + 1
        ld      a, (circle_cx)
        sub     b
        ld      d, a            ; D = cx - dx

        ; Draw row at cy + dy
        ld      a, (circle_cy)
        ld      hl, circle_dy
        add     a, (hl)
        ld      e, a
        ld      b, c
        push    bc
        push    de
        call    draw_hline
        pop     de
        pop     bc

        ; If dy != 0, draw row at cy - dy
        ld      a, (circle_dy)
        or      a
        jr      z, circle_next_dy

        ld      e, a
        ld      a, (circle_cy)
        sub     e
        ld      e, a
        call    draw_hline

circle_next_dy:
        ld      a, (circle_dy)
        inc     a
        ld      hl, circle_r
        cp      (hl)
        jr      c, circle_dy_loop
        jr      z, circle_dy_loop

circle_done:
        ret

; HL = B * C
multiply:
        ld      hl, 0
        ld      a, b
        or      a
        ret     z
        ld      b, 0
mul_loop:
        add     hl, bc
        dec     a
        jr      nz, mul_loop
        ret

; A = floor(sqrt(BC))
isqrt:
        ld      hl, 0
        ld      de, 1
        xor     a
isqrt_loop:
        add     hl, de
        push    hl
        or      a
        sbc     hl, bc
        pop     hl
        jr      z, isqrt_exact
        jr      nc, isqrt_done
        inc     a
        inc     de
        inc     de
        jr      isqrt_loop
isqrt_exact:
        inc     a
isqrt_done:
        ret

; D = x, E = y, B = width
draw_hline:
        push    bc
        push    de
hline_loop:
        call    plot_pixel
        inc     d
        djnz    hline_loop
        pop     de
        pop     bc
        ret

; D = x, E = y
draw_2x2_black:
        push    de
        call    unplot_pixel
        inc     d
        call    unplot_pixel
        inc     e
        call    unplot_pixel
        dec     d
        call    unplot_pixel
        pop     de
        ret

; D = x, E = y
draw_nose:
        push    de
        call    unplot_pixel
        inc     d
        call    unplot_pixel
        inc     d
        call    unplot_pixel
        inc     d
        call    unplot_pixel
        pop     de
        push    de
        inc     e
        call    unplot_pixel
        inc     d
        call    unplot_pixel
        pop     de
        ret

; ============================================
; Snow system
; Flake entry (4 bytes): x, y, speed, drawn
; ============================================
init_snow:
        ld      hl, snowflakes
        ld      b, NUM_FLAKES

init_flake_loop:
        call    random
        ld      (hl), a         ; x (0..255)
        inc     hl

        call    random
        and     0x3F            ; y (0..63)
        ld      (hl), a
        inc     hl

        call    random
        and     0x01
        inc     a               ; speed (1..2)
        ld      (hl), a
        inc     hl

        ld      (hl), 0         ; drawn = 0
        inc     hl

        djnz    init_flake_loop

        ld      hl, pile_height
        ld      de, pile_height + 1
        ld      bc, 255
        ld      (hl), 192
        ldir
        ret

update_snow:
        ld      a, (snow_active)
        or      a
        ret     z

        ld      ix, snowflakes
        ld      b, NUM_FLAKES

update_flake_loop:
        push    bc

        ld      d, (ix+0)       ; x
        ld      e, (ix+1)       ; y

        ; Erase previous position if it was drawn
        ld      a, (ix+3)
        or      a
        jr      z, flake_no_erase
        call    unplot_pixel
flake_no_erase:

        ; new_y = y + speed
        ld      a, e
        add     a, (ix+2)
        ld      e, a

        ; Check pile_height[x]
        ld      l, d
        ld      h, 0
        ld      bc, pile_height
        add     hl, bc
        ld      a, (hl)         ; A = pile_height[x]

        cp      e               ; pile_height[x] <= new_y?
        jr      c, flake_landed
        jr      z, flake_landed

        ; Still falling: update y and draw if sky pixel is empty
        ld      (ix+1), e
        call    test_pixel
        jr      nz, flake_hidden

        call    plot_pixel
        ld      (ix+3), 1
        jr      next_flake

flake_hidden:
        ld      (ix+3), 0
        jr      next_flake

flake_landed:
        ; Pile one pixel if column hasn't reached PILE_STOP
        cp      PILE_STOP + 1
        jr      c, reset_flake
        dec     a
        ld      (hl), a
        ld      e, a
        call    plot_pixel

reset_flake:
        call    random
        ld      (ix+0), a       ; new random x
        ld      (ix+1), 0       ; y = 0
        call    random
        and     0x01
        inc     a               ; speed = 1..2
        ld      (ix+2), a
        ld      (ix+3), 0       ; drawn = 0

next_flake:
        ld      de, 4
        add     ix, de

        pop     bc
        djnz    update_flake_loop
        ret

; 16-bit Galois LFSR (preserves BC, DE, HL)
random:
        push    hl
        ld      hl, (rand_seed)
        add     hl, hl
        jr      nc, rand_no_xor
        ld      a, l
        xor     0x2D
        ld      l, a
rand_no_xor:
        ld      (rand_seed), hl
        ld      a, l
        pop     hl
        ret

check_pile_stop:
        ld      hl, pile_height
        ld      b, 0            ; 256 columns
check_loop:
        ld      a, (hl)
        cp      PILE_STOP + 1
        ret     nc              ; any column > PILE_STOP -> keep snowing
        inc     hl
        djnz    check_loop

        xor     a
        ld      (snow_active), a
        ret

; ============================================
; AY Sound - Jingle Bells (1.7734 MHz clock)
; ============================================
init_ay:
        ld      a, 7
        call    ay_write_reg
        ld      a, 0x3E         ; Tone A enabled, noise off
        call    ay_write_data

        ld      a, 8
        call    ay_write_reg
        xor     a               ; Channel A volume = 0
        call    ay_write_data
        ret

update_music:
        ld      a, (music_timer)
        or      a
        jr      nz, music_countdown

        ld      hl, (music_ptr)
read_note:
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        inc     hl

        ; Check 0xFFFF end-of-song marker
        ld      a, d
        and     e
        cp      0xFF
        jr      nz, play_note

        ld      hl, music_data
        jr      read_note

play_note:
        ld      a, (hl)         ; duration in frames
        inc     hl
        ld      (music_ptr), hl
        ld      (music_timer), a

        ld      a, d
        or      e
        jr      z, silence_note

        ld      a, 0            ; Tone A fine
        call    ay_write_reg
        ld      a, e
        call    ay_write_data

        ld      a, 1            ; Tone A coarse
        call    ay_write_reg
        ld      a, d
        call    ay_write_data

        ld      a, 8            ; Channel A volume
        call    ay_write_reg
        ld      a, 0x0D
        call    ay_write_data
        ret

silence_note:
        ld      a, 8
        call    ay_write_reg
        xor     a
        call    ay_write_data
        ret

music_countdown:
        dec     a
        ld      (music_timer), a
        ret

ay_write_reg:
        ld      bc, AY_REG
        out     (c), a
        ret

ay_write_data:
        ld      bc, AY_DATA
        out     (c), a
        ret

; ============================================
; Data
; ============================================
rainbow_text:
        defm    "MERRYXMAS PAUL"

rainbow_x:
        defb    20, 33, 46, 59, 72, 98, 111, 124, 137, 150, 163, 176, 189, 202

rainbow_y:
        defb    55, 42, 32, 25, 22, 20, 19, 19, 20, 22, 25, 32, 42, 55

rainbow_colors:
        defb    2, 3, 4, 5, 6, 7, 2, 3, 4, 5, 6, 7, 2, 3

char_bitmaps:
        defb    'A', 0x18, 0x24, 0x42, 0x81, 0xFF, 0x81, 0x81, 0x00
        defb    'B', 0xFE, 0x81, 0x81, 0xFE, 0x81, 0x81, 0xFE, 0x00
        defb    'C', 0x3E, 0x41, 0x80, 0x80, 0x80, 0x41, 0x3E, 0x00
        defb    'D', 0xFC, 0x82, 0x81, 0x81, 0x81, 0x82, 0xFC, 0x00
        defb    'E', 0xFF, 0x80, 0x80, 0xFE, 0x80, 0x80, 0xFF, 0x00
        defb    'F', 0xFF, 0x80, 0x80, 0xFE, 0x80, 0x80, 0x80, 0x00
        defb    'G', 0x3E, 0x41, 0x80, 0x8F, 0x81, 0x41, 0x3E, 0x00
        defb    'H', 0x81, 0x81, 0x81, 0xFF, 0x81, 0x81, 0x81, 0x00
        defb    'I', 0x7E, 0x18, 0x18, 0x18, 0x18, 0x18, 0x7E, 0x00
        defb    'J', 0x1F, 0x04, 0x04, 0x04, 0x84, 0x84, 0x78, 0x00
        defb    'K', 0x82, 0x84, 0x88, 0xF0, 0x88, 0x84, 0x82, 0x00
        defb    'L', 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0xFF, 0x00
        defb    'M', 0x81, 0xC3, 0xA5, 0x99, 0x81, 0x81, 0x81, 0x00
        defb    'N', 0x81, 0xC1, 0xA1, 0x91, 0x89, 0x85, 0x83, 0x00
        defb    'O', 0x3C, 0x42, 0x81, 0x81, 0x81, 0x42, 0x3C, 0x00
        defb    'P', 0xFE, 0x81, 0x81, 0xFE, 0x80, 0x80, 0x80, 0x00
        defb    'Q', 0x3C, 0x42, 0x81, 0x81, 0x89, 0x46, 0x3D, 0x00
        defb    'R', 0xFE, 0x81, 0x81, 0xFE, 0x90, 0x88, 0x87, 0x00
        defb    'S', 0x3E, 0x41, 0x80, 0xFE, 0x01, 0x81, 0x3E, 0x00
        defb    'T', 0xFF, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18, 0x00
        defb    'U', 0x81, 0x81, 0x81, 0x81, 0x81, 0x42, 0x3C, 0x00
        defb    'V', 0x81, 0x81, 0x81, 0x42, 0x42, 0x24, 0x18, 0x00
        defb    'W', 0x81, 0x81, 0x81, 0x99, 0xA5, 0xC3, 0x42, 0x00
        defb    'X', 0x81, 0x42, 0x24, 0x18, 0x24, 0x42, 0x81, 0x00
        defb    'Y', 0x81, 0x42, 0x24, 0x18, 0x18, 0x18, 0x18, 0x00
        defb    'Z', 0xFF, 0x02, 0x04, 0x18, 0x20, 0x40, 0xFF, 0x00
        defb    ' ', 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
        defb    '!', 0x18, 0x18, 0x18, 0x18, 0x18, 0x00, 0x18, 0x00
        defb    0

; AY 12-bit periods for 1.7734 MHz:
; C5=212, D5=189, E5=168, F5=159, G5=141
music_data:
        ; "Jin-gle bells,"
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    22
        defw    0
        defb    2
        ; "jin-gle bells,"
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    22
        defw    0
        defb    2
        ; "jin-gle all the way!"
        defw    168
        defb    10
        defw    0
        defb    2
        defw    141
        defb    10
        defw    0
        defb    2
        defw    212
        defb    14
        defw    0
        defb    2
        defw    189
        defb    6
        defw    0
        defb    2
        defw    168
        defb    34
        defw    0
        defb    4
        ; "Oh what fun it is"
        defw    159
        defb    10
        defw    0
        defb    2
        defw    159
        defb    10
        defw    0
        defb    2
        defw    159
        defb    14
        defw    0
        defb    2
        defw    159
        defb    6
        defw    0
        defb    2
        defw    159
        defb    10
        defw    0
        defb    2
        ; "to ride in a"
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    10
        defw    0
        defb    2
        defw    168
        defb    6
        defw    0
        defb    2
        defw    168
        defb    6
        defw    0
        defb    2
        ; "one-horse o-pen sleigh!"
        defw    168
        defb    10
        defw    0
        defb    2
        defw    189
        defb    10
        defw    0
        defb    2
        defw    189
        defb    10
        defw    0
        defb    2
        defw    168
        defb    10
        defw    0
        defb    2
        defw    189
        defb    22
        defw    0
        defb    2
        defw    141
        defb    22
        defw    0
        defb    14
        ; End marker
        defw    0xFFFF

; Variables
snowflakes:
        defs    NUM_FLAKES * 4

pile_height:
        defs    256

music_ptr:
        defw    0

music_timer:
        defb    0

snow_active:
        defb    0

circle_cx:
        defb    0

circle_cy:
        defb    0

circle_r:
        defb    0

circle_dy:
        defb    0

circle_r2:
        defw    0

rand_seed:
        defw    12345

char_count:
        defb    0

char_search_tmp:
        defw    0
        
END start
