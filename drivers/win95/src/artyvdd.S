# ARTYVDD: Windows 95 mini-VDD for the Arty 7 SVGA w HW Acceleration (ASVGA) display driver.
#
# Windows 95's display VxD (VDD, built into VMM32.VXD) virtualises the standard VGA for
# every VM, but knows nothing about the ASVGA extension our display driver
# (ARTYSVGA.DRV) programs: index/data ports 0x1CE/0x1CF, linear framebuffer at 0xE0000000.
# A mini-VDD is how a display card tells the VDD about its extended state. This one:
#
#  - PRE_HIRES_TO_VGA (the VDD is about to give the screen to a full-screen DOS VM, or to
#    message mode): saves the ASVGA registers and switches ASVGA off, so the scanout shows
#    the VGA state the VDD then restores for that VM.
#  - Coming back, Windows 95's VDD sends INT 2Fh AX=4002h to the system VM; ARTYSVGA.DRV
#    then sets its ASVGA mode again, reloads the palette and has USER repaint the desktop
#    (see "mini-VDD functions" below for why that is not done here). POST_VGA_TO_HIRES
#    (restore the saved mode, keeping memory) is implemented for a VDD that calls it.
#  - DISPLAY_DRIVER_DISABLING (driver going away): forgets the saved mode, so nothing turns
#    ASVGA back on behind the driver's back.
#  - Traps 0x1CE/0x1CF for DOS VMs: a DOS VM that owns the screen (full screen) reaches
#    the hardware; one that does not (a window, or the background) has its ASVGA writes
#    dropped and reads 0xFFFF, so a VGA BIOS mode set in a windowed DOS box (QEMU's
#    SeaVGABIOS writes ASVGA ENABLE = 0) cannot switch the desktop off. The system VM (the
#    display driver) is never trapped.
#  - The ASVGA watch (see "the ASVGA watch"): ARTYSVGA.DRV tells us through our protected-mode
#    API (INT 2Fh 1684h by name, AX = 0 mode off / changing, 1 mode on) when its mode is on;
#    while it is, the system VM owns the screen and nothing was handed away, a 100 ms check
#    puts the mode back if ASVGA was switched off anyway (the board: every CrystalMark test).
#
# Debug builds: --defsym LOGALL=1 logs every mini-VDD call and every trapped ASVGA access;
# --defsym LEAKTEST=1 lets DOS VMs' ASVGA writes through (reproduces the board's CrystalMark
# picture loss in QEMU); --defsym NOHEAL=1 turns the watch off.
#
# The VDD loads the mini-VDD named by the display's registry key (DEFAULT\minivdd, from
# arty_svga.inf) as a dynamic VxD (Sys_Dynamic_Device_Init); a static load (Device_Init)
# works the same way.
#
# Build: GNU as (32-bit) + ld + tools/mkle.py (drivers/win95/Makefile). Register usage as
# in the DDK: mini-VDD functions get the VM handle in EBX and the client registers in EBP,
# and preserve every register they do not return something in.
#
# Log: text on I/O port 0xE9 (QEMU -debugcon; ignored on the board), like ARTYSVGA.DRV.

        .intel_syntax noprefix
        # debug log on port 0xE9 (QEMU -debugcon). NOLOG builds leave it out: on the board each
        # OUT can stall the CPU while the UART catches up, which changes the timing of Disable
        .macro  OUT_E9
        .ifndef NOLOG
        out     0xE9, al
        .endif
        .endm
        .code32
        .include "vxd.inc"

        .set ASVGA_INDEX, 0x01CE
        .set ASVGA_DATA,  0x01CF
        .set ASVGA_ENABLE, 4
        .set ASVGA_ENABLED,  0x01
        .set ASVGA_NOCLEARMEM, 0x80
        .set WATCH_MS, 100              # the ASVGA watch's period
        .set WATCH_HEAL, 1              # times in a row ASVGA must be seen off before it is put back

        .text

# ================================================================ DDB (exported as ordinal 1)
        DDB     "ARTYVDD ", ARTYVDD_DDB, 4, 0, VDD_Init_Order, control, pm_api

# ================================================================ control procedure
# EAX = message, EBX = VM handle. CF set = failure.
control:
        cmp     eax, Sys_Dynamic_Device_Init
        je      init
        cmp     eax, Device_Init
        je      init
        cmp     eax, W32_DEVICEIOCONTROL        # (a Win32 caller: ARTYDD32.DLL, see dioc)
        je      dioc
        cmp     eax, Sys_VM_Terminate   # Windows is exiting: hands off ASVGA from now on
        je      1f
        cmp     eax, System_Exit
        jne     2f
1:      mov     byte ptr [drv_off], 1
2:      clc
        ret

# ================================================================ init
init:
        pushad
        cmp     byte ptr [initialized], 0
        jne     8f
        mov     esi, offset msg_init
        call    log

        mov     ecx, 0                  # ASVGA present?
        call    asvga_get
        cmp     ax, 0xB0C0
        jb      9f
        cmp     ax, 0xB0C5
        ja      9f

        VXDCALL VMM_ID, Get_Sys_VM_Handle
        mov     [sys_vm], ebx

        VXDCALL VDD_ID, VDD_Get_Mini_Dispatch_Table
        mov     eax, ecx
        mov     esi, offset msg_table
        call    log
        call    loghex
        call    lognl
        mov     esi, offset hooks       # (index, handler) pairs, index -1 ends
1:      mov     eax, [esi]
        cmp     eax, -1
        je      2f
        cmp     eax, ecx                # an older VDD with a shorter table: skip
        jae     3f
        mov     edx, [esi + 4]
        mov     [edi + eax * 4], edx
3:      add     esi, 8
        jmp     1b
2:
        .ifdef LOGALL                   # debug: log every mini-VDD call, chaining to the entry
        mov     esi, 0                  # there (ours or the VDD's default)
4:      cmp     esi, ecx
        jae     5f
        cmp     esi, NBR_MINI_VDD_FUNCTIONS
        jae     5f
        mov     edx, [edi + esi * 4]
        mov     [orig_tab + esi * 4], edx
        test    edx, edx                # no entry: the VDD skips the call; log only the
        jnz     7f                      # notification-type ones (no result expected)
        bt      [log_null_mask], esi
        jnc     6f
        mov     dword ptr [orig_tab + esi * 4], offset null_fn
7:
        mov     edx, [lstub_tab + esi * 4]
        mov     [edi + esi * 4], edx
6:      inc     esi
        jmp     4b
5:
        .endif
        mov     edx, ASVGA_INDEX        # trap the ASVGA ports, except for the system VM
        mov     esi, offset io_asvga
        VXDCALL VMM_ID, Install_IO_Handler
        jc      9f
        mov     edx, ASVGA_DATA
        mov     esi, offset io_asvga
        VXDCALL VMM_ID, Install_IO_Handler
        jc      9f
        mov     ebx, [sys_vm]
        mov     edx, ASVGA_INDEX
        VXDCALL VMM_ID, Disable_Local_Trapping
        mov     edx, ASVGA_DATA
        VXDCALL VMM_ID, Disable_Local_Trapping

        mov     eax, WATCH_MS           # the ASVGA watch (see watch_timeout)
        xor     edx, edx
        mov     esi, offset watch_timeout
        VXDCALL VMM_ID, Set_Global_Time_Out

        mov     byte ptr [initialized], 1
8:      popad
        clc
        ret
9:      mov     esi, offset msg_fail
        call    log
        popad
        stc
        ret

# ================================================================ mini-VDD functions
# Each is called with EBX = VM handle, EBP = client registers; all registers preserved.
#
# What Windows 95's VDD actually calls (QEMU, logged with every hook installed): going to
# a full-screen DOS VM, PRE_HIRES_TO_VGA then POST_HIRES_TO_VGA (in the DOS VM's
# context), then INT 2Fh 4001h to the system VM; coming back, only SAVE_REGISTERS /
# RESTORE_REGISTERS (many times, for each VM's VGA state) and INT 2Fh 4002h -
# PRE/POST_VGA_TO_HIRES are not called, because ARTYSVGA.DRV does not register with the
# VDD (VDD_DRIVER_REGISTER; doing that hung Windows' restart in QEMU, docs/KNOWN_ISSUES.md).
# So the display driver sets its mode again on 4002h; POST_VGA_TO_HIRES is kept for a VDD
# that does call it. Other functions keep the VDD's defaults.
        .macro  HOOK name, action
hook_\name:
        pushfd
        pushad
        call    \action
        popad
        popfd
        ret
        .endm

        HOOK    PRE_HIRES_TO_VGA, asvga_save_off
        HOOK    POST_VGA_TO_HIRES, asvga_restore
        HOOK    DISPLAY_DRIVER_DISABLING, asvga_forget

        .balign 4
hooks:
        .irp    i, PRE_HIRES_TO_VGA, POST_VGA_TO_HIRES, DISPLAY_DRIVER_DISABLING
        .long   \i, hook_\i
        .endr
        .long   -1

        .ifdef LOGALL
# ---- debug: a logging stub per mini-VDD function. Logs "MV <fn> <VM> <S|D> <ASVGA enable>"
# (repeats of the same line are counted, not printed), then jumps to the original entry.
        .macro  LSTUB i
lstub_\i:
        pushfd
        pushad
        mov     eax, \i
        call    log_call
        popad
        popfd
        jmp     dword ptr [orig_tab + \i * 4]
        .endm
        .irp    i, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48
        LSTUB   \i
        .endr
        .balign 4
lstub_tab:
        .irp    i, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48
        .long   lstub_\i
        .endr
orig_tab:       .fill   NBR_MINI_VDD_FUNCTIONS, 4, 0
# empty slots that get a logging stub anyway: 4-9, 13-15, 26, 28, 29, 39, 40, 45, 46, 48
log_null_mask:  .long   (0x3F << 4) | (7 << 13) | (1 << 26) | (3 << 28)
                .long   (3 << (39 - 32)) | (3 << (45 - 32)) | (1 << (48 - 32))
null_fn:        ret
last_fn:        .long   -1
last_vm:        .long   0
last_en:        .long   0
last_rep:       .long   0

# log_call: EAX = function, EBX = VM. ASVGA index register kept.
log_call:
        mov     esi, eax
        mov     dx, ASVGA_INDEX
        in      ax, dx
        push    eax
        mov     ax, ASVGA_ENABLE
        out     dx, ax
        inc     edx
        in      ax, dx
        movzx   edi, ax                 # EDI = ASVGA enable
        dec     edx
        pop     eax
        out     dx, ax
        cmp     esi, [last_fn]
        jne     1f
        cmp     ebx, [last_vm]
        jne     1f
        cmp     edi, [last_en]
        jne     1f
        inc     dword ptr [last_rep]
        ret
1:      cmp     dword ptr [last_rep], 0
        je      2f
        push    esi
        mov     esi, offset msg_rep
        call    log
        mov     eax, [last_rep]
        call    loghex
        call    lognl
        pop     esi
2:      mov     [last_fn], esi
        mov     [last_vm], ebx
        mov     [last_en], edi
        mov     dword ptr [last_rep], 0
        push    esi
        mov     esi, offset msg_mv
        call    log
        pop     eax
        call    loghex
        mov     eax, ebx
        call    loghex
        mov     al, 'D'
        cmp     ebx, [sys_vm]
        jne     3f
        mov     al, 'S'
3:      OUT_E9
        mov     al, ' '
        OUT_E9
        mov     eax, edi
        call    loghex
        call    lognl
        ret
msg_mv:         .asciz  "MV "
msg_io:         .asciz  "IO vm owner type port data "
msg_rep:        .asciz  "MV  (repeated) "
        .endif

# ================================================================ ASVGA state
# asvga_save_off: if ASVGA is on, save its registers and switch it off.
asvga_save_off:
        mov     byte ptr [away], 1      # the screen is going to a DOS VM / message mode
        call    index_save
        mov     ecx, ASVGA_ENABLE
        call    asvga_get
        test    al, ASVGA_ENABLED
        jz      9f
        mov     edi, offset saved
        mov     ecx, 1                  # XRES .. Y_OFFSET (1..9)
1:      call    asvga_get
        mov     [edi + ecx * 2], ax
        inc     ecx
        cmp     ecx, 10
        jb      1b
        mov     byte ptr [saved_valid], 1
        mov     ecx, ASVGA_ENABLE
        xor     eax, eax
        call    asvga_set
        mov     esi, offset msg_off
        call    log
        mov     eax, ebx                # (the VM getting the screen)
        call    loghex
        movzx   eax, word ptr [saved + 2 * 1]
        call    loghex
        movzx   eax, word ptr [saved + 2 * 2]
        call    loghex
        movzx   eax, word ptr [saved + 2 * 3]
        call    loghex
        movzx   eax, word ptr [saved + 2 * 4]
        call    loghex
        call    lognl
9:      call    index_restore
        ret

# asvga_restore: program the saved mode again, keeping the framebuffer contents.
asvga_restore:
        cmp     byte ptr [saved_valid], 0
        je      9f
        mov     byte ptr [away], 0
        call    index_save
        mov     ecx, ASVGA_ENABLE
        xor     eax, eax
        call    asvga_set
        mov     esi, offset restore_order
1:      movzx   ecx, byte ptr [esi]
        test    ecx, ecx
        jz      2f
        movzx   eax, word ptr [saved + ecx * 2]
        call    asvga_set
        inc     esi
        jmp     1b
2:      mov     ecx, ASVGA_ENABLE
        movzx   eax, word ptr [saved + 2 * ASVGA_ENABLE]
        or      eax, ASVGA_NOCLEARMEM
        call    asvga_set
        mov     byte ptr [saved_valid], 0
        mov     esi, offset msg_on
        call    log
        call    index_restore
9:      ret

# ---- the ASVGA watch
# Windows 95's VDD does an INT 10h mode set in every new DOS VM - also in the hidden ones the
# system creates for Win32 console programs (CrystalMark starts one for each test). The VGA
# BIOS's mode set writes ASVGA ENABLE = 0. io_asvga drops that write for a VM that does not own
# the screen (and does in QEMU), but on the board the desktop still went to the VGA picture at
# every CrystalMark test, with no screen switch (PRE_HIRES_TO_VGA) and so no INT 2Fh 4002h to
# bring it back (docs/KNOWN_ISSUES.md). So, whatever switches it off: every WATCH_MS a global
# event looks at ASVGA while the display driver's mode is on (it says so through pm_api, which
# also gives us its registers), the system VM owns the screen and the screen has not been
# handed away (PRE_HIRES_TO_VGA, until the driver's next "on"). ASVGA off there WATCH_HEAL
# times in a row: program the driver's mode again, keeping the framebuffer.
watch_timeout:                          # (global time-out: re-arm, then the work in an event)
        pushad
        mov     eax, WATCH_MS
        xor     edx, edx
        mov     esi, offset watch_timeout
        VXDCALL VMM_ID, Set_Global_Time_Out
        cmp     byte ptr [drv_on], 0
        je      9f
        cmp     byte ptr [drv_off], 0
        jne     9f
        xor     edx, edx
        mov     esi, offset watch_event
        VXDCALL VMM_ID, Schedule_Global_Event
9:      popad
        ret

watch_event:
        .ifdef NOHEAL                   # (test build: no watch)
        ret
        .endif
        pushad
        cmp     byte ptr [drv_on], 0
        je      9f
        cmp     byte ptr [drv_off], 0
        jne     9f
        mov     ebx, [sys_vm]
        VXDCALL VDD_ID, VDD_Get_VM_Info
        cmp     edi, [sys_vm]           # the system VM owns the screen?
        jne     8f
        call    index_save
        mov     ecx, ASVGA_ENABLE
        call    asvga_get
        test    al, ASVGA_ENABLED
        jz      2f
        mov     byte ptr [w_off], 0     # on: fine
        jmp     7f
2:      cmp     byte ptr [away], 0      # off, and nobody was given the screen
        jne     7f
        inc     byte ptr [w_off]
        cmp     byte ptr [w_off], WATCH_HEAL
        jb      7f
        mov     byte ptr [w_off], 0
        mov     esi, offset restore_order
4:      movzx   ecx, byte ptr [esi]
        test    ecx, ecx
        jz      5f
        movzx   eax, word ptr [w_regs + ecx * 2]
        call    asvga_set
        inc     esi
        jmp     4b
5:      mov     ecx, ASVGA_ENABLE
        movzx   eax, word ptr [w_regs + 2 * ASVGA_ENABLE]
        or      eax, ASVGA_NOCLEARMEM
        call    asvga_set
        mov     esi, offset msg_heal
        call    log
        movzx   eax, word ptr [w_regs + 2 * 1]
        call    loghex
        movzx   eax, word ptr [w_regs + 2 * 2]
        call    loghex
        movzx   eax, word ptr [w_regs + 2 * 3]
        call    loghex
        movzx   eax, word ptr [w_regs + 2 * 4]
        call    loghex
        call    lognl
7:      call    index_restore
        jmp     9f
8:      mov     byte ptr [w_off], 0
9:      popad
        ret

# pm_api: ARTYSVGA.DRV's calls (protected-mode API, entry from INT 2Fh 1684h by name; EBX = VM,
# EBP = client registers). Client AX = 0: the driver's mode is off or about to change (set_mode,
# Disable at Windows exit) - the watch keeps its hands off. AX = 1: its mode is on - the watch
# remembers the ASVGA registers now and keeps them on.
pm_api:
        pushad
        movzx   eax, word ptr [ebp + Client_EAX]
        cmp     eax, 2
        je      pm_pages
        cmp     eax, 1
        je      1f
        mov     byte ptr [drv_on], 0
        jmp     9f
1:      call    index_save
        mov     ecx, 1
2:      call    asvga_get
        mov     [w_regs + ecx * 2], ax
        inc     ecx
        cmp     ecx, 10
        jb      2b
        call    index_restore
        mov     byte ptr [w_off], 0
        mov     byte ptr [away], 0      # (the driver set its mode again after a screen switch)
        mov     byte ptr [drv_on], 1
9:      mov     esi, offset msg_api
        call    log
        movzx   eax, word ptr [ebp + Client_EAX]
        call    loghex
        movzx   eax, word ptr [w_regs + 2 * 4]
        call    loghex
        call    lognl
        popad
        ret

# pm_api AX = 2 (the blitter's paged copies): the page-table entries of ECX pages from linear page EDX... - client
# ECX = the first linear page number, EDX = the number of pages (1-512), ESI = the linear address of a buffer of EDX
# dwords (the driver's DGROUP). _CopyPageTable copies the PTEs there; client AX = 1 when every page is present
# (bit 0), else 0 (the driver then draws with the CPU).
pm_pages:
        mov     ecx, [ebp + Client_EDX]         # pages
        test    ecx, ecx
        jz      8f
        cmp     ecx, 512
        ja      8f
        push    0                               # flags
        push    dword ptr [ebp + Client_ESI]    # PageBuf
        push    ecx                             # nPages
        push    dword ptr [ebp + Client_ECX]    # LinPgNum
        VXDCALL VMM_ID, _CopyPageTable
        add     esp, 16
        test    eax, eax
        jz      8f
        mov     esi, [ebp + Client_ESI]
        mov     ecx, [ebp + Client_EDX]
1:      test    byte ptr [esi], 1               # present
        jz      8f
        add     esi, 4
        loop    1b
        mov     word ptr [ebp + Client_EAX], 1
        popad
        ret
8:      mov     word ptr [ebp + Client_EAX], 0
        popad
        ret

# ---- Win32 callers (DeviceIoControl on "\\.\ARTYVDD"; runs in the caller's process context): ESI = DIOCParams,
# ECX = the control code. 0 (DIOC_OPEN) and -1 (DIOC_CLOSEHANDLE): EAX = 0. Code 1, the page table of a system-memory
# source for the blitter's paged copies (ARTYDD32.DLL's DirectDraw blits from system memory, as pm_pages for the
# 16-bit driver): in = { the first linear page number, the number of pages (1-512) }, out = that many page-table
# entries; *lpcbBytesReturned = 4 x pages when every page is present, else 0 (the DLL then copies with the CPU).
# Anything else: EAX = 1 (ERROR_INVALID_FUNCTION).
        .set DIOC_code, 12
        .set DIOC_in, 16
        .set DIOC_insize, 20
        .set DIOC_out, 24
        .set DIOC_outsize, 28
        .set DIOC_retsize, 32
dioc:
        test    ecx, ecx
        jz      7f
        cmp     ecx, -1
        je      7f
        cmp     ecx, 1
        jne     6f
        pushad
        mov     edi, [esi + DIOC_retsize]
        test    edi, edi
        jz      1f
        mov     dword ptr [edi], 0
1:      cmp     dword ptr [esi + DIOC_insize], 8
        jb      8f
        mov     ebx, [esi + DIOC_in]
        mov     ecx, [ebx + 4]                  # pages
        test    ecx, ecx
        jz      8f
        cmp     ecx, 512
        ja      8f
        lea     eax, [ecx * 4]
        cmp     [esi + DIOC_outsize], eax
        jb      8f
        push    esi
        push    0                               # flags
        push    dword ptr [esi + DIOC_out]      # PageBuf
        push    ecx                             # nPages
        push    dword ptr [ebx]                 # LinPgNum
        VXDCALL VMM_ID, _CopyPageTable
        add     esp, 16
        pop     esi
        test    eax, eax
        jz      8f
        mov     ebx, [esi + DIOC_in]
        mov     ecx, [ebx + 4]
        mov     edx, [esi + DIOC_out]
2:      test    byte ptr [edx], 1               # present
        jz      8f
        add     edx, 4
        loop    2b
        mov     ecx, [ebx + 4]
        shl     ecx, 2
        mov     edi, [esi + DIOC_retsize]
        test    edi, edi
        jz      8f
        mov     [edi], ecx
8:      popad
7:      xor     eax, eax
        clc
        ret
6:      mov     eax, 1
        clc
        ret

# index_save / index_restore: keep the ASVGA index register across our own accesses (the
# system VM may be between its index and data writes)
index_save:
        push    eax
        push    edx
        mov     edx, ASVGA_INDEX
        in      ax, dx
        mov     [saved_index], ax
        pop     edx
        pop     eax
        ret
index_restore:
        push    eax
        push    edx
        mov     edx, ASVGA_INDEX
        mov     ax, [saved_index]
        out     dx, ax
        pop     edx
        pop     eax
        ret

# asvga_forget: the display driver is disabling itself (Windows exit): never turn ASVGA
# back on after this. (Called by the VDD on VDD_DRIVER_UNREGISTER, which ARTYSVGA.DRV does
# not use either; harmless.)
asvga_forget:
        mov     byte ptr [saved_valid], 0
        mov     byte ptr [drv_on], 0
        ret

# asvga_get: AX <- ASVGA register ECX. asvga_set: ASVGA register ECX <- AX.
asvga_get:
        push    edx
        push    eax
        mov     dx, ASVGA_INDEX
        mov     ax, cx
        out     dx, ax
        pop     eax
        inc     edx
        in      ax, dx
        pop     edx
        ret

asvga_set:
        push    edx
        push    eax
        mov     dx, ASVGA_INDEX
        mov     ax, cx
        out     dx, ax
        pop     eax
        inc     edx
        out     dx, ax
        pop     edx
        ret

# ================================================================ I/O trap: 0x1CE / 0x1CF
# EBX = VM, ECX = access type, EDX = port, EAX = data (out) / result (in).
# Only DOS VMs get here (the system VM's trapping is off).
io_asvga:
        test    ecx, ~(Byte_Output | Word_Input)        # string / dword / rep: split it
        jz      1f
        VXDCALL VMM_ID, Simulate_IO
        ret
1:      push    edi
        push    eax
        push    ecx
        push    edx
        push    esi
        VXDCALL VDD_ID, VDD_Get_VM_Info
        cmp     edi, ebx                # does this VM own the screen (full screen)?
        .ifdef LOGALL
        pushfd
        pushad
        mov     esi, offset msg_io
        call    log
        mov     eax, ebx
        call    loghex
        mov     eax, edi                # (the screen owner)
        call    loghex
        mov     eax, [esp + 44]        # ECX (type)
        call    loghex
        mov     eax, [esp + 40]         # EDX (port)
        call    loghex
        mov     eax, [esp + 48]        # EAX (data)
        call    loghex
        call    lognl
        popad
        popfd
        .endif
        pop     esi
        pop     edx
        pop     ecx
        pop     eax
        pop     edi
        je      io_physical
        .ifdef LEAKTEST                 # test build: let DOS VMs' ASVGA writes through (what
        test    ecx, Byte_Output        # the board shows), to test the ASVGA watch in QEMU
        jnz     io_physical
        .endif
        test    ecx, Byte_Output        # no: drop writes, reads see no ASVGA
        jnz     9f
        mov     ax, 0xFFFF
9:      ret
io_physical:
        cmp     ecx, Byte_Output
        je      1f
        cmp     ecx, Word_Input
        je      2f
        cmp     ecx, Word_Output
        je      3f
        in      al, dx
        ret
1:      out     dx, al
        ret
2:      in      ax, dx
        ret
3:      out     dx, ax
        ret

# ================================================================ log (port 0xE9)
log:                                    # the NUL-terminated string at ESI
        push    eax
        push    esi
1:      lodsb
        test    al, al
        jz      2f
        OUT_E9
        jmp     1b
2:      pop     esi
        pop     eax
        ret

loghex:                                 # EAX as 8 hex digits and a space
        push    eax
        push    ebx
        push    ecx
        mov     ebx, eax
        mov     ecx, 8
1:      rol     ebx, 4
        mov     al, bl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      OUT_E9
        loop    1b
        mov     al, ' '
        OUT_E9
        pop     ecx
        pop     ebx
        pop     eax
        ret

lognl:
        push    eax
        mov     al, 10
        OUT_E9
        pop     eax
        ret

# ================================================================ data
        .balign 4
sys_vm:         .long   0
saved:          .fill   10, 2, 0        # ASVGA registers 0..9 (0 unused)
saved_valid:    .byte   0
saved_index:    .word   0
w_regs:         .fill   10, 2, 0        # the watch: the driver's ASVGA registers 1..9 (4 = ENABLE)
w_off:          .byte   0               # times in a row ASVGA was seen off
away:           .byte   0               # the screen was handed away (PRE_HIRES_TO_VGA) and not yet back
drv_on:         .byte   0               # ARTYSVGA.DRV's mode is on, in w_regs (pm_api)
drv_off:        .byte   0               # Windows is exiting
initialized:    .byte   0
restore_order:  .byte   1, 2, 3, 6, 7, 5, 8, 9, 0

msg_init:       .asciz  "ARTYVDD: init\n"
msg_fail:       .asciz  "ARTYVDD: no ASVGA hardware or no I/O traps, not loaded\n"
msg_table:      .asciz  "ARTYVDD: mini-VDD table entries "
msg_off:        .asciz  "ARTYVDD: ASVGA off for VM, saved x y bpp enable "
msg_on:         .asciz  "ARTYVDD: ASVGA mode restored\n"
msg_heal:       .asciz  "ARTYVDD: ASVGA found off behind the driver's back, mode put back: x y bpp enable "
msg_api:        .asciz  "ARTYVDD: driver says mode off(0)/on(1), its enable: "
