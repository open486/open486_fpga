# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# CD-ROM drive at POST: every disc becomes files to walk and tracks (docs/CDROM_AUDIO.md section 6). An .iso is one
# file and, if the drive has tracks (CD_AUDIO), one data track. A .cue is read (up to 16 KB) and parsed by the rules
# of tools/discimg.py (sdcard.py checks a cue sheet the same way before it copies it): FILE "name" BINARY (the root
# directory's *.BIN files, long name then 8.3 name, case ignored, UTF-8 names as the directory shows them), TRACK nn
# MODE1/2048 | MODE1/2352 | MODE2/2352 | AUDIO (1, 2, 3, ... up to 99), INDEX nn mm:ss:ff, PREGAP, POSTGAP, FLAGS
# (PRE, DCP), REM (SESSION 2 or more: refused), CATALOG, CDTEXTFILE, TITLE, PERFORMER, SONGWRITER, ISRC; anything
# else refuses the sheet with its line. Its files are laid end to end in the disc's image space (each from a whole
# 512-byte block); its tracks' positions: the files' sectors one after another, PREGAP / POSTGAP sectors in no file;
# a track ends where the next one's first index is (same file) or at its file's end.
# DS = 40h, FS = EBDA, GS = CD_LSEG; BX = the disc (its offset in the list).

        .set CUE_BIN,  0x4000           # (CD_CSEG) the *.BIN files (= CD_BSEG:0)
        .set CUE_PT,   0xE000           # (CD_CSEG) the tracks as parsed, 32 bytes each
        .set CUE_NM,   0xFF00           # (CD_CSEG) an 8.3 name as text
        .set P_MODE,   0                # 0 MODE1/2048, 1 MODE1/2352, 2 MODE2/2352, 3 AUDIO
        .set P_FL,     1                # bit 0 PRE, 1 DCP, 2 INDEX 01, 3 INDEX 00, 4 another index
        .set P_LINE,   2                # its TRACK line (word)
        .set P_W,      4                # its file (word)
        .set P_SS,     6                # bytes per sector in the file (word)
        .set P_I0,     8                # INDEX 00, 01, the smallest other one (file sectors)
        .set P_I1,     12
        .set P_IX,     16
        .set P_PRE,    20               # PREGAP, POSTGAP (sectors)
        .set P_POST,   24
        .set P_FSZ,    28               # its file's size (bytes)

# every disc: its files and tracks
cd_prep:
        mov     word ptr fs:[E_CD_WN], 0
        mov     word ptr gs:[CD_VARS + V_KN], 0
        movzx   cx, byte ptr fs:[E_CD_N]
        test    cx, cx
        jz      9f
        xor     bx, bx
1:      push    cx
        xor     eax, eax
        mov     gs:[bx + L_FL], al
        mov     gs:[bx + L_WN], ax
        mov     gs:[bx + L_KN], ax
        mov     gs:[bx + L_CNT], ax
        mov     gs:[bx + L_LINE], ax
        mov     gs:[bx + L_SEC], eax
        mov     gs:[bx + L_IMG], eax
        mov     gs:[bx + L_LOUT], eax
        mov     ax, fs:[E_CD_WN]
        mov     gs:[bx + L_W0], ax
        mov     ax, gs:[CD_VARS + V_KN]
        mov     gs:[bx + L_K0], ax
        cmp     byte ptr gs:[bx + L_KIND], 0
        jne     3f
        mov     eax, gs:[bx + L_SIZE]   # an .iso: one file
        shr     eax, 11
        mov     gs:[bx + L_SEC], eax
        mov     gs:[bx + L_LOUT], eax
        shl     eax, 2
        mov     gs:[bx + L_IMG], eax
        mov     eax, gs:[bx + L_CLUS]
        mov     edx, gs:[bx + L_SIZE]
        xor     edi, edi
        mov     si, 0xFFFF
        call    cd_wadd
        jc      8f
        test    byte ptr fs:[E_CD_FL], 2        # ... and one data track (not past the track pool's 19 bits: a DVD
        jz      8f                              # image stays one data track of its size, as before)
        mov     eax, gs:[bx + L_SEC]
        cmp     eax, 0x80000
        jae     8f
        mov     gs:[CD_VARS + V_K + 4], eax
        mov     dword ptr gs:[CD_VARS + V_K], 0x40000000
        mov     dword ptr gs:[CD_VARS + V_K + 8], 0
        mov     dword ptr gs:[CD_VARS + V_K + 12], 0x000200
        call    cd_kadd
        jmp     8f
3:      test    byte ptr fs:[E_CD_FL], 2        # a .cue: the drive needs tracks
        jnz     4f
        or      byte ptr gs:[bx + L_FL], 0x08
        jmp     8f
4:      call    cd_cue
8:      pop     cx
        add     bx, 1 << L_SHIFT
        dec     cx
        jnz     1b
9:      ret

# a file to walk for disc BX: first cluster EAX, EDX bytes, first image block EDI, its *.BIN entry SI (FFFFh: an
# .iso) -> V_WI. CF: no room (the disc: too fragmented)
cd_wadd:
        pushad
        push    es
        mov     bp, fs:[E_CD_WN]
        cmp     bp, CD_WMAX
        jae     8f
        inc     word ptr fs:[E_CD_WN]
        inc     word ptr gs:[bx + L_WN]
        mov     gs:[CD_VARS + V_WI], bp
        shl     bp, W_SHIFT
        push    CD_WSEG
        pop     es
        mov     es:[bp + W_CUR], eax
        mov     es:[bp + W_BASE], edi
        mov     es:[bp + W_BIN], si
        mov     cl, fs:[E_CD_SHIFT]     # clusters: the size, rounded up
        add     cl, 9
        mov     eax, edx
        shr     eax, cl
        mov     esi, 1
        shl     esi, cl
        dec     esi
        test    edx, esi
        jz      1f
        inc     eax
1:      mov     es:[bp + W_LEFT], eax
        xor     ecx, ecx
        mov     es:[bp + W_RUNK], ecx
        mov     es:[bp + W_RUNN], ecx
        mov     es:[bp + W_CNT], ecx    # (and W_SLOT)
        mov     dx, bx
        shr     dx, L_SHIFT
        mov     es:[bp + W_DISC], dl
        mov     byte ptr es:[bp + W_FL], 0
        test    eax, eax
        jnz     2f
        mov     byte ptr es:[bp + W_FL], 0x80   # (empty: nothing to walk)
2:      pop     es
        popad
        clc
        ret
8:      or      byte ptr gs:[bx + L_FL], 0x01
        pop     es
        popad
        stc
        ret

# a track for disc BX: V_K's four dwords (the pool's). CF: no room (the disc: too fragmented)
cd_kadd:
        pushad
        push    es
        mov     di, gs:[CD_VARS + V_KN]
        cmp     di, CD_KMAX
        jae     8f
        inc     word ptr gs:[CD_VARS + V_KN]
        inc     word ptr gs:[bx + L_KN]
        shl     di, 4
        push    CD_KSEG
        pop     es
        xor     si, si
1:      mov     eax, gs:[CD_VARS + V_K + si]
        mov     es:[di], eax
        add     di, 4
        add     si, 4
        cmp     si, 16
        jb      1b
        pop     es
        popad
        clc
        ret
8:      or      byte ptr gs:[bx + L_FL], 0x01
        pop     es
        popad
        stc
        ret

# ---------------------------------------------------------------- a .cue disc
# disc BX: its cue sheet read, parsed, its files and tracks added; else nothing of it kept and the disc marked: a bad
# sheet (L_LINE its line, 0: none), unreadable, or too fragmented (no room)
cd_cue:
        mov     word ptr gs:[CD_VARS + V_TN], 0
        mov     word ptr gs:[CD_VARS + V_FB], 0xFFFF
        mov     dword ptr gs:[CD_VARS + V_IB], 0
        mov     word ptr gs:[CD_VARS + V_LN], 0
        cmp     dword ptr gs:[bx + L_SIZE], CD_CUEMAX
        ja      7f
        call    cd_cread
        jc      6f
        push    es
        push    CD_CSEG
        pop     es
        call    cd_parse
        jc      5f
        call    cd_pos
5:      pop     es
        jnc     9f
        test    byte ptr gs:[bx + L_FL], 0x01   # (no room)
        jnz     8f
7:      or      byte ptr gs:[bx + L_FL], 0x04
        mov     ax, gs:[CD_VARS + V_LN]
        mov     gs:[bx + L_LINE], ax
        jmp     8f
6:      or      byte ptr gs:[bx + L_FL], 0x02
8:      mov     ax, gs:[bx + L_W0]
        mov     fs:[E_CD_WN], ax
        mov     ax, gs:[bx + L_K0]
        mov     gs:[CD_VARS + V_KN], ax
        xor     ax, ax
        mov     gs:[bx + L_WN], ax
        mov     gs:[bx + L_KN], ax
9:      ret

# disc BX's cue sheet -> CD_CSEG:0, V_CN its length. CF: unreadable
cd_cread:
        pushad
        push    es
        mov     eax, gs:[bx + L_SIZE]
        mov     gs:[CD_VARS + V_CN], ax
        add     eax, 511
        shr     eax, 9
        mov     dx, ax                  # sectors to read
        mov     eax, gs:[bx + L_CLUS]
        push    CD_CSEG
        pop     es
        xor     di, di
        mov     bp, 64                  # (a chain that loops)
1:      mov     cl, fs:[E_CD_SHIFT]
        mov     si, 1
        shl     si, cl
        cmp     si, dx
        jbe     2f
        mov     si, dx
2:      mov     cx, si
        call    cd_clba
        call    cd_rd
        jc      8f
        shl     si, 9
        add     di, si
        shr     si, 9
        sub     dx, si
        jz      7f
        dec     bp
        jz      8f
        call    cd_fat
        jc      8f
        cmp     eax, 2
        jb      8f
        cmp     eax, fs:[E_CD_MAXC]
        jae     8f
        jmp     1b
7:      pop     es
        popad
        clc
        ret
8:      pop     es
        popad
        stc
        ret

# the sheet at ES:0 (V_CN bytes): line by line (CR, LF, CR LF, VT, FF, 1Ch-1Eh end a line), blanks (tab, space,
# 1Fh) round it off, the keyword's handler gets the rest (ES:SI .. DI). CF: refused at line V_LN (0: no tracks)
cd_parse:
        mov     word ptr gs:[CD_VARS + V_LN], 0
        xor     si, si
        cmp     word ptr gs:[CD_VARS + V_CN], 3 # a UTF-8 byte order mark
        jb      1f
        cmp     word ptr es:[0], 0xBBEF
        jne     1f
        cmp     byte ptr es:[2], 0xBF
        jne     1f
        mov     si, 3
1:      cmp     si, gs:[CD_VARS + V_CN]
        jae     80f
        inc     word ptr gs:[CD_VARS + V_LN]
        mov     di, si
2:      cmp     di, gs:[CD_VARS + V_CN]
        jae     4f
        mov     al, es:[di]
        call    cd_brk
        je      3f
        inc     di
        jmp     2b
3:      mov     bp, di                  # the next line: after the break (CR LF: both)
        inc     bp
        cmp     byte ptr es:[di], 13
        jne     31f
        cmp     bp, gs:[CD_VARS + V_CN]
        jae     31f
        cmp     byte ptr es:[bp], 10
        jne     31f
        inc     bp
31:     mov     gs:[CD_VARS + V_NX], bp
        jmp     51f
4:      mov     gs:[CD_VARS + V_NX], di
51:     cmp     si, di                  # the blanks round it
        jae     6f
        mov     al, es:[si]
        call    cd_isws
        jne     52f
        inc     si
        jmp     51b
52:     mov     al, es:[di - 1]
        call    cd_isws
        jne     53f
        dec     di
        jmp     52b
53:     call    p_tok                   # the keyword, then the blanks after it
54:     cmp     si, di
        jae     57f
        mov     al, es:[si]
        call    cd_isws
        jne     57f
        inc     si
        jmp     54b
57:     lea     bp, cue_kw
58:     cmp     byte ptr cs:[bp], 0
        je      79f                     # (an unknown keyword)
        call    cd_kweq
        je      59f
        add     bp, 2
        jmp     58b
59:     call    word ptr cs:[bp]
        jc      79f
6:      mov     si, gs:[CD_VARS + V_NX]
        jmp     1b
79:     stc
        ret
80:     cmp     word ptr gs:[CD_VARS + V_TN], 0
        jne     81f
        mov     word ptr gs:[CD_VARS + V_LN], 0
        stc
        ret
81:     clc
        ret

# ZF: AL ends a line / is a blank
cd_brk: cmp     al, 10
        je      9f
        cmp     al, 13
        je      9f
        cmp     al, 11
        je      9f
        cmp     al, 12
        je      9f
        cmp     al, 0x1C
        jb      8f
        cmp     al, 0x1E
        ja      8f
        cmp     al, al
        ret
8:      cmp     al, 10                  # (AL is not 10 here: ZF clear)
9:      ret
cd_isws:
        cmp     al, ' '
        je      9f
        cmp     al, 9
        je      9f
        cmp     al, 0x1F
9:      ret

# the token ES:V_KS .. V_KE against CS:BP (upper case, 0-ended), case ignored: ZF equal; BP past the 0
cd_kweq:
        push    si
        push    ax
        push    dx
        mov     si, gs:[CD_VARS + V_KS]
        xor     dl, dl
1:      mov     al, cs:[bp]
        inc     bp
        test    al, al
        jz      3f
        cmp     si, gs:[CD_VARS + V_KE]
        jae     2f
        mov     ah, al
        mov     al, es:[si]
        inc     si
        call    cd_up
        cmp     al, ah
        je      1b
2:      mov     dl, 1
        jmp     1b
3:      cmp     si, gs:[CD_VARS + V_KE]
        je      4f
        mov     dl, 1
4:      cmp     dl, 0
        pop     dx
        pop     ax
        pop     si
        ret

# ES:SI .. DI: one blank or more, skipped. CF: none
p_ws1:  cmp     si, di
        jae     8f
        mov     al, es:[si]
        call    cd_isws
        jne     8f
1:      inc     si
        cmp     si, di
        jae     9f
        mov     al, es:[si]
        call    cd_isws
        je      1b
9:      clc
        ret
8:      stc
        ret
# a token (no blanks) -> V_KS .. V_KE, SI past it. CF: none
p_tok:  mov     gs:[CD_VARS + V_KS], si
1:      cmp     si, di
        jae     2f
        mov     al, es:[si]
        call    cd_isws
        je      2f
        inc     si
        jmp     1b
2:      mov     gs:[CD_VARS + V_KE], si
        cmp     si, gs:[CD_VARS + V_KS]
        jne     9f
        stc
        ret
9:      clc
        ret
# decimal digits -> EAX. CF: none
p_num:  push    edx
        push    cx
        xor     eax, eax
        mov     cx, si
1:      cmp     si, di
        jae     2f
        movzx   edx, byte ptr es:[si]
        sub     dl, '0'
        cmp     dl, 9
        ja      2f
        imul    eax, eax, 10
        add     eax, edx
        inc     si
        jmp     1b
2:      cmp     si, cx
        pop     cx
        pop     edx
        jne     9f
        stc
        ret
9:      clc
        ret
# mm:ss:ff -> EAX sectors (seconds under 60, frames under 75). CF: not a time
p_msf:  push    ecx
        call    p_num
        jc      8f
        imul    ecx, eax, 60
        call    p_colon
        jc      8f
        call    p_num
        jc      8f
        cmp     eax, 60
        jae     8f
        add     ecx, eax
        imul    ecx, ecx, 75
        call    p_colon
        jc      8f
        call    p_num
        jc      8f
        cmp     eax, 75
        jae     8f
        add     eax, ecx
        pop     ecx
        clc
        ret
8:      pop     ecx
        stc
        ret
p_colon:
        cmp     si, di
        jae     8f
        cmp     byte ptr es:[si], ':'
        jne     8f
        inc     si
        clc
        ret
8:      stc
        ret
# BP = the last track parsed (CF: none yet)
p_last: mov     bp, gs:[CD_VARS + V_TN]
        test    bp, bp
        jz      8f
        dec     bp
        shl     bp, 5
        add     bp, CUE_PT
        clc
        ret
8:      stc
        ret

# ---- the keywords: the rest at ES:SI .. DI; CF: refused
# FILE "name" TYPE / FILE name TYPE; TYPE BINARY; the name a *.BIN file of the root directory
h_file: mov     bp, si
        cmp     si, di
        jae     8f
        cmp     byte ptr es:[si], '"'
        jne     2f
        lea     cx, [si + 1]            # "name": to the next quote, then blanks, the type, the end
        mov     si, cx
1:      cmp     si, di
        jae     2f
        cmp     byte ptr es:[si], '"'
        je      11f
        inc     si
        jmp     1b
11:     mov     dx, si
        inc     si
        call    p_ws1
        jc      2f
        call    p_tok
        jc      2f
        cmp     si, di
        je      3f
2:      mov     si, bp                  # name TYPE
        call    p_tok
        jc      8f
        mov     cx, gs:[CD_VARS + V_KS]
        mov     dx, si
        call    p_ws1
        jc      8f
        call    p_tok
        jc      8f
        cmp     si, di
        jne     8f
3:      lea     bp, cue_binary
        call    cd_kweq
        jne     8f
        call    cd_match
        jc      8f
        mov     gs:[CD_VARS + V_FB], ax
        clc
        ret
8:      stc
        ret

# TRACK nn MODE: the next number (up to 99), after a FILE; its file: the previous track's if the FILE is the same,
# else a new one at the end of the disc's image space
h_track:
        call    p_num
        jc      8f
        mov     edx, eax
        call    p_ws1
        jc      8f
        call    p_tok
        jc      8f
        cmp     si, di
        jne     8f
        xor     cx, cx                  # CX = the mode
        lea     bp, cue_modes
1:      cmp     byte ptr cs:[bp], 0
        je      8f
        call    cd_kweq
        je      2f
        inc     cx
        jmp     1b
2:      cmp     word ptr gs:[CD_VARS + V_FB], 0xFFFF
        je      8f
        movzx   eax, word ptr gs:[CD_VARS + V_TN]
        inc     eax
        cmp     edx, eax
        jne     8f
        cmp     eax, 99
        ja      8f
        mov     bp, ax                  # the track's record, zero
        dec     bp
        shl     bp, 5
        add     bp, CUE_PT
        xor     eax, eax
        xor     si, si
3:      mov     es:[bp + si], eax
        add     si, 4
        cmp     si, 32
        jb      3b
        mov     es:[bp + P_MODE], cl
        mov     ax, 2352
        test    cl, cl
        jnz     31f
        mov     ax, 2048
31:     mov     es:[bp + P_SS], ax
        mov     ax, gs:[CD_VARS + V_LN]
        mov     es:[bp + P_LINE], ax
        mov     dx, gs:[CD_VARS + V_FB] # DX = its *.BIN entry
        mov     si, dx
        shl     si, 7
        mov     eax, es:[si + CUE_BIN + B_SIZE]
        mov     es:[bp + P_FSZ], eax
        cmp     word ptr gs:[CD_VARS + V_TN], 0
        je      4f
        mov     ax, es:[bp - 32 + P_W]  # the same FILE as the track before: its file
        push    ds
        push    CD_WSEG
        pop     ds
        mov     si, ax
        shl     si, W_SHIFT
        cmp     dx, [si + W_BIN]
        pop     ds
        je      5f
4:      mov     si, dx                  # a new file
        shl     si, 7
        mov     eax, es:[si + CUE_BIN + B_CLUS]
        mov     edi, gs:[CD_VARS + V_IB]
        mov     si, dx
        mov     edx, es:[bp + P_FSZ]
        call    cd_wadd
        jc      8f
        mov     eax, edx                # its blocks: the size, rounded up
        shr     eax, 9
        test    dx, 511
        jz      41f
        inc     eax
41:     add     gs:[CD_VARS + V_IB], eax
        mov     ax, gs:[CD_VARS + V_WI]
5:      mov     es:[bp + P_W], ax
        inc     word ptr gs:[CD_VARS + V_TN]
        clc
        ret
8:      stc
        ret

# INDEX nn mm:ss:ff (in the track's file)
h_index:
        call    p_num
        jc      8f
        mov     edx, eax
        call    p_ws1
        jc      8f
        call    p_msf
        jc      8f
        cmp     si, di
        jne     8f
        call    p_last
        jc      8f
        test    edx, edx
        jnz     1f
        mov     es:[bp + P_I0], eax
        or      byte ptr es:[bp + P_FL], 0x08
        jmp     9f
1:      cmp     edx, 1
        jne     2f
        mov     es:[bp + P_I1], eax
        or      byte ptr es:[bp + P_FL], 0x04
        jmp     9f
2:      test    byte ptr es:[bp + P_FL], 0x10
        jz      3f
        cmp     eax, es:[bp + P_IX]
        jae     9f
3:      mov     es:[bp + P_IX], eax
        or      byte ptr es:[bp + P_FL], 0x10
9:      clc
        ret
8:      stc
        ret

# PREGAP / POSTGAP mm:ss:ff
h_pregap:
        mov     cx, P_PRE
        jmp     1f
h_postgap:
        mov     cx, P_POST
1:      call    p_msf
        jc      8f
        cmp     si, di
        jne     8f
        call    p_last
        jc      8f
        add     bp, cx
        mov     es:[bp], eax
        clc
        ret
8:      stc
        ret

# FLAGS: PRE, DCP (others ignored)
h_flags:
        call    p_last
        jc      8f
        mov     dx, bp
        and     byte ptr es:[bp + P_FL], 0xFC
1:      cmp     si, di
        jae     9f
        mov     al, es:[si]
        call    cd_isws
        jne     2f
        inc     si
        jmp     1b
2:      call    p_tok
        lea     bp, cue_pre
        call    cd_kweq
        jne     3f
        xchg    bp, dx
        or      byte ptr es:[bp + P_FL], 1
        xchg    bp, dx
3:      lea     bp, cue_dcp
        call    cd_kweq
        jne     1b
        mov     bp, dx
        or      byte ptr es:[bp + P_FL], 2
        jmp     1b
9:      clc
        ret
8:      stc
        ret

# REM: a comment; REM SESSION n with n of 2 or more: a disc of more sessions, refused
h_rem:  mov     cx, si
        add     cx, 7
        cmp     cx, di
        ja      9f
        mov     gs:[CD_VARS + V_KS], si
        mov     gs:[CD_VARS + V_KE], cx
        lea     bp, cue_session
        call    cd_kweq
        jne     9f
        mov     si, cx
        call    p_ws1
        jc      9f
        call    p_num
        jc      9f
        cmp     eax, 2
        jae     8f
9:      clc
        ret
8:      stc
        ret
h_skip: clc
        ret

# the *.BIN file named ES:CX .. DX (UTF-8) -> AX its entry: the long names first, then the 8.3 names. CF: none
cd_match:
        push    bx
        xor     ax, ax
1:      cmp     ax, gs:[CD_VARS + V_BN]
        jae     3f
        mov     bx, ax
        shl     bx, 7
        add     bx, CUE_BIN
        cmp     byte ptr es:[bx], 0
        je      2f
        call    cd_ncmp
        je      7f
2:      inc     ax
        jmp     1b
3:      xor     ax, ax
4:      cmp     ax, gs:[CD_VARS + V_BN]
        jae     8f
        call    cd_83
        mov     bx, CUE_NM
        call    cd_ncmp
        je      7f
        inc     ax
        jmp     4b
7:      pop     bx
        clc
        ret
8:      pop     bx
        stc
        ret

# entry AX's 8.3 name as text at ES:CUE_NM: its base (blanks off; 05h as E5h) and ".BIN"
cd_83:  pusha
        mov     si, ax
        shl     si, 7
        add     si, CUE_BIN + B_SHORT
        mov     di, CUE_NM
        xor     bx, bx
1:      mov     al, es:[si + bx]
        test    bx, bx
        jnz     2f
        cmp     al, 5
        jne     2f
        mov     al, 0xE5
2:      mov     es:[di + bx], al
        inc     bx
        cmp     bx, 8
        jb      1b
3:      test    bx, bx
        jz      4f
        cmp     byte ptr es:[di + bx - 1], ' '
        jne     4f
        dec     bx
        jmp     3b
4:      mov     dword ptr es:[di + bx], 0x4E49422E      # ".BIN"
        mov     byte ptr es:[di + bx + 4], 0
        popa
        ret

# the name ES:CX .. DX (UTF-8: a character above FFh as '?', as the directory keeps long names; a bad byte as '?')
# against the text at ES:BX (0-ended), case ignored (ASCII and Latin-1 letters): ZF equal
cd_ncmp:
        pusha
        mov     si, cx
1:      cmp     si, dx
        jae     7f
        mov     al, es:[si]
        inc     si
        cmp     al, 0x80
        jb      5f
        cmp     al, 0xC2
        jb      4f
        cmp     al, 0xDF
        ja      2f
        call    nc_cont                 # 2 bytes: up to 7FFh
        jc      4f
        mov     ah, al
        mov     al, es:[si]
        inc     si
        cmp     ah, 0xC3
        ja      4f                      # (above FFh)
        and     al, 0x3F
        shl     ah, 6
        or      al, ah
        jmp     5f
2:      cmp     al, 0xEF
        ja      3f
        call    nc_cont                 # 3 bytes: '?'
        jc      4f
        inc     si
        call    nc_cont
        jc      4f
        inc     si
        jmp     4f
3:      cmp     al, 0xF4
        ja      4f
        call    nc_cont                 # 4 bytes: two UTF-16 units, '??'
        jc      4f
        inc     si
        call    nc_cont
        jc      4f
        inc     si
        call    nc_cont
        jc      4f
        inc     si
        mov     al, '?'
        call    nc_one
        jne     8f
4:      mov     al, '?'
5:      call    nc_one
        jne     8f
        jmp     1b
7:      cmp     byte ptr es:[bx], 0
8:      popa
        ret
nc_cont:
        cmp     si, dx
        jae     8f
        push    ax
        mov     al, es:[si]
        and     al, 0xC0
        cmp     al, 0x80
        pop     ax
        jne     8f
        clc
        ret
8:      stc
        ret
# AL against ES:BX (BX moves on), case ignored: ZF equal
nc_one: push    ax
        mov     ah, es:[bx]
        test    ah, ah
        jz      8f
        inc     bx
        call    cd_upx
        xchg    al, ah
        call    cd_upx
        cmp     al, ah
        pop     ax
        ret
8:      or      ah, 1
        pop     ax
        ret
# AL in upper case: ASCII and Latin-1 letters
cd_upx: cmp     al, 'a'
        jb      9f
        cmp     al, 'z'
        jbe     8f
        cmp     al, 0xE0
        jb      9f
        cmp     al, 0xF7
        je      9f
        cmp     al, 0xFE
        ja      9f
8:      sub     al, 0x20
9:      ret

# ---- the positions (tools/discimg.py parse_cue): each track's start, count, image byte, into the disc's tracks;
# the disc's size (the last data track's end; no data track: the lead-out), lead-out, image blocks. CF: refused
# (V_LN: the track's line; 0: the disc too long), or no room (L_FL bit 0)
cd_pos: mov     cx, gs:[CD_VARS + V_TN]
        mov     bp, CUE_PT              # every track has INDEX 01
        mov     dx, cx
1:      mov     ax, es:[bp + P_LINE]
        mov     gs:[CD_VARS + V_LN], ax
        test    byte ptr es:[bp + P_FL], 0x04
        jz      8f
        add     bp, 32
        dec     dx
        jnz     1b
        xor     eax, eax
        mov     gs:[CD_VARS + V_FL], eax
        mov     gs:[CD_VARS + V_EX], eax
        mov     gs:[CD_VARS + V_DS], eax
        mov     gs:[CD_VARS + V_LO], eax
        mov     word ptr gs:[CD_VARS + V_PW], 0xFFFF
        mov     bp, CUE_PT
3:      mov     ax, es:[bp + P_LINE]
        mov     gs:[CD_VARS + V_LN], ax
        movzx   esi, word ptr es:[bp + P_SS]    # its file: whole sectors
        mov     eax, es:[bp + P_FSZ]
        xor     edx, edx
        div     esi
        test    edx, edx
        jnz     8f
        mov     edi, eax                # EDI = the file's sectors
        mov     dx, es:[bp + P_W]
        cmp     dx, gs:[CD_VARS + V_PW]
        je      4f
        cmp     word ptr gs:[CD_VARS + V_PW], 0xFFFF
        mov     gs:[CD_VARS + V_PW], dx
        je      4f
        mov     eax, gs:[CD_VARS + V_PS]        # a new file: after the one before
        add     gs:[CD_VARS + V_FL], eax
4:      mov     gs:[CD_VARS + V_PS], edi
        mov     eax, gs:[CD_VARS + V_FL]        # start = the file's + INDEX 01 + the gaps so far + its PREGAP
        add     eax, es:[bp + P_I1]
        add     eax, gs:[CD_VARS + V_EX]
        add     eax, es:[bp + P_PRE]
        mov     gs:[CD_VARS + V_ST], eax
        mov     edx, es:[bp + P_PRE]
        add     edx, es:[bp + P_POST]
        add     gs:[CD_VARS + V_EX], edx
        cmp     cx, 1                   # its end: the next track's first index (same file), else the file's end
        je      5f
        mov     dx, es:[bp + 32 + P_W]
        cmp     dx, es:[bp + P_W]
        jne     5f
        mov     dx, es:[bp + 32 + P_SS]
        cmp     dx, es:[bp + P_SS]
        jne     8f
        mov     edi, es:[bp + 32 + P_I1]
        test    byte ptr es:[bp + 32 + P_FL], 0x08
        jz      41f
        cmp     edi, es:[bp + 32 + P_I0]
        jbe     41f
        mov     edi, es:[bp + 32 + P_I0]
41:     test    byte ptr es:[bp + 32 + P_FL], 0x10
        jz      5f
        cmp     edi, es:[bp + 32 + P_IX]
        jbe     5f
        mov     edi, es:[bp + 32 + P_IX]
5:      sub     edi, es:[bp + P_I1]     # EDI = its sectors
        jbe     8f
        mov     eax, gs:[CD_VARS + V_ST]        # { control, mode, start }
        and     eax, 0x7FFFF
        movzx   edx, byte ptr es:[bp + P_MODE]
        shl     edx, 26
        or      eax, edx
        cmp     byte ptr es:[bp + P_MODE], 3
        je      51f
        or      eax, 0x40000000         # data: 4
51:     movzx   edx, byte ptr es:[bp + P_FL]
        and     dl, 3                   # PRE +1, DCP +2
        shl     edx, 28
        or      eax, edx
        mov     gs:[CD_VARS + V_K], eax
        mov     gs:[CD_VARS + V_K + 4], edi
        movzx   esi, word ptr es:[bp + P_SS]    # image byte / 16: the file's block x 32 + INDEX 01 x sector / 16
        shr     esi, 4
        mov     eax, es:[bp + P_I1]
        mul     esi
        push    eax
        push    ds
        push    CD_WSEG
        pop     ds
        movzx   esi, word ptr es:[bp + P_W]
        shl     si, W_SHIFT
        mov     eax, [si + W_BASE]
        pop     ds
        shl     eax, 5
        pop     edx
        add     eax, edx
        and     eax, 0x0FFFFFFF
        mov     gs:[CD_VARS + V_K + 8], eax
        mov     eax, gs:[CD_VARS + V_ST]        # its start as MSF
        call    cd_msf
        mov     gs:[CD_VARS + V_K + 12], eax
        call    cd_kadd
        jc      9f
        mov     eax, gs:[CD_VARS + V_ST]
        add     eax, edi
        cmp     byte ptr es:[bp + P_MODE], 3
        je      52f
        mov     gs:[CD_VARS + V_DS], eax
52:     add     eax, es:[bp + P_POST]
        mov     gs:[CD_VARS + V_LO], eax
        add     bp, 32
        dec     cx
        jnz     3b
        mov     word ptr gs:[CD_VARS + V_LN], 0 # the disc
        mov     eax, gs:[CD_VARS + V_LO]
        cmp     eax, 0x80000
        jae     8f
        mov     gs:[bx + L_LOUT], eax
        mov     edx, gs:[CD_VARS + V_DS]
        test    edx, edx
        jz      6f
        mov     eax, edx
6:      mov     gs:[bx + L_SEC], eax
        mov     eax, gs:[CD_VARS + V_IB]
        mov     gs:[bx + L_IMG], eax
        clc
        ret
8:      stc
9:      ret

        .section .rodata
cue_kw: .asciz "FILE"
        .word   h_file
        .asciz "TRACK"
        .word   h_track
        .asciz "INDEX"
        .word   h_index
        .asciz "PREGAP"
        .word   h_pregap
        .asciz "POSTGAP"
        .word   h_postgap
        .asciz "FLAGS"
        .word   h_flags
        .asciz "REM"
        .word   h_rem
        .asciz "CATALOG"
        .word   h_skip
        .asciz "CDTEXTFILE"
        .word   h_skip
        .asciz "TITLE"
        .word   h_skip
        .asciz "PERFORMER"
        .word   h_skip
        .asciz "SONGWRITER"
        .word   h_skip
        .asciz "ISRC"
        .word   h_skip
        .byte   0
cue_modes:   .asciz "MODE1/2048"
             .asciz "MODE1/2352"
             .asciz "MODE2/2352"
             .asciz "AUDIO"
             .byte  0
cue_binary:  .asciz "BINARY"
cue_pre:     .asciz "PRE"
cue_dcp:     .asciz "DCP"
cue_session: .asciz "SESSION"
        .text
