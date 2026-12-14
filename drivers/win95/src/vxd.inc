# Macros and constants for a Windows 95 VxD written with GNU as (see tools/mkle.py).
# Numbers are from the Windows 95 DDK (VMM.INC, VDD.INC, MINIVDD.INC).

# ---- dynamic links: INT 20h followed by (device ID << 16) | service number. VMM patches
# the six bytes into a direct call the first time they run.
        .macro  VXDCALL dev, svc
        int     0x20
        .long   (\dev << 16) | \svc
        .endm

        .set VMM_ID, 0x0001
        .set VDD_ID, 0x000A

# VMM services
        .set Get_Cur_VM_Handle,        0x0001
        .set Get_Sys_VM_Handle,        0x0003
        .set Schedule_Global_Event,    0x000E
        .set Set_Global_Time_Out,      0x003C
        .set _CopyPageTable,           0x0061   # (C: LinPgNum, nPages, PageBuf, flags; VMM.H index 97)
        .set Simulate_IO,              0x0094
        .set Install_IO_Handler,       0x0096
        .set Enable_Global_Trapping,   0x0097
        .set Enable_Local_Trapping,    0x0098
        .set Disable_Global_Trapping,  0x0099
        .set Disable_Local_Trapping,   0x009A

# VDD services
        .set VDD_Get_Mini_Dispatch_Table, 0x000E   # -> EDI = table, ECX = number of entries
        .set VDD_Get_VM_Info,             0x0010   # -> EDI = VM that owns the CRTC

# ---- control messages (EAX at the control procedure)
        .set Sys_Critical_Init,        0x0000
        .set Device_Init,              0x0001
        .set Init_Complete,            0x0002
        .set Sys_VM_Init,              0x0003
        .set Sys_VM_Terminate,         0x0004
        .set System_Exit,              0x0005
        .set Sys_Dynamic_Device_Init,  0x001B
        .set Sys_Dynamic_Device_Exit,  0x001C
        .set W32_DEVICEIOCONTROL,      0x0023   # ECX = control code, ESI = DIOCParams; EAX = 0 ok, else an error

        .set VDD_Init_Order,           0x28000000
        .set UNDEFINED_DEVICE_ID,      0

# ---- client register structure (EBP at hooks): offsets
        .set Client_EDI,   0x00
        .set Client_ESI,   0x04
        .set Client_EBX,   0x10
        .set Client_EDX,   0x14
        .set Client_ECX,   0x18
        .set Client_EAX,   0x1C

# ---- I/O trap types (ECX at an I/O handler)
        .set Byte_Input,   0x00
        .set Byte_Output,  0x04
        .set Word_Input,   0x08
        .set Word_Output,  0x0C

# ---- mini-VDD dispatch table indices (MINIVDD.INC)
        .set REGISTER_DISPLAY_DRIVER,   0
        .set PRE_HIRES_TO_VGA,          4
        .set POST_HIRES_TO_VGA,         5
        .set PRE_VGA_TO_HIRES,          6
        .set POST_VGA_TO_HIRES,         7
        .set SAVE_REGISTERS,            8
        .set RESTORE_REGISTERS,         9
        .set ENABLE_TRAPS,             13
        .set DISABLE_TRAPS,            14
        .set DISPLAY_DRIVER_DISABLING, 26
        .set PRE_CRTC_MODE_CHANGE,     28
        .set POST_CRTC_MODE_CHANGE,    29
        .set CHECK_HIRES_MODE,         35
        .set PRE_HIRES_SAVE_RESTORE,   39
        .set POST_HIRES_SAVE_RESTORE,  40
        .set SAVE_MESSAGE_MODE_STATE,  45
        .set PRE_INT_10_MODE_SET,      48
        .set NBR_MINI_VDD_FUNCTIONS,   49

# ---- the Device Descriptor Block (DDK_VERSION 4.0 layout, 0x50 bytes)
        .macro  DDB name, label, major, minor, init_order, control, pm_api=0
        .globl  \label
        .balign 4
\label:
        .long   0                       # DDB_Next (VMM)
        .word   0x0400                  # DDB_SDK_Version
        .word   UNDEFINED_DEVICE_ID     # DDB_Req_Device_Number
        .byte   \major, \minor          # DDB_Dev_Major/Minor_Version
        .word   0                       # DDB_Flags
        .ascii  "\name"                 # DDB_Name: 8 characters, space padded
        .long   \init_order             # DDB_Init_Order
        .long   \control                # DDB_Control_Proc
        .long   0, \pm_api, 0, 0        # V86 / PM API procedures and CS:IPs
        .long   0                       # DDB_Reference_Data
        .long   0, 0                    # service table and its size
        .long   0                       # DDB_Win32_Service_Table
        .ascii  "verP"                  # DDB_Prev ('Prev')
        .long   0x50                    # DDB_Size
        .ascii  "1vsR2vsR3vsR"          # DDB_Reserved1..3 ('Rsv1' ...)
        .endm
