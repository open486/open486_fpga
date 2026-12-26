.intel_syntax noprefix
.code16
.set SIM_PORT, 0x888C
.text
_start: cli
cld
xor ax,ax
mov ss,ax
mov sp,0x7000
mov es,ax
mov si, offset gdt
mov di,0x1000
mov cx,28
rep movsw es:[di],cs:[si]
mov ds,ax
lgdtd cs:[gdtr]
mov eax,cr0
or al,1
mov cr0,eax
.byte 0x66,0xEA
.long 0xF0000+pm32
.word 0x08
.p2align 3
gdt: .quad 0
.quad 0x00CF9A000000FFFF
.quad 0x00CF92000000FFFF
.quad 0x00CFFA000000FFFF
.quad 0x00CFF2000000FFFF
.quad 0x0000890018000067
.quad 0
gdtr: .word 55
.long 0x1000
idtr: .word 0x7FF
.long 0x2000
.code32
pm32: mov ax,0x10
mov ds,ax
mov es,ax
mov ss,ax
mov esp,0x7000
mov edi,0x1800
mov ecx,26
xor eax,eax
rep stosd
mov dword ptr [0x1804],0x6000
mov dword ptr [0x1808],0x10
mov word ptr [0x1866],0x68
mov eax,offset h40+0xF0000
mov ecx,0x2200
call gate
mov eax,offset h41+0xF0000
mov ecx,0x2208
call gate
lidt cs:[idtr+0xF0000]
mov ax,0x28
ltr ax
jmp go
gate: mov [ecx],ax
mov word ptr [ecx+2],0x08
mov word ptr [ecx+4],0xEE00
shr eax,16
mov [ecx+6],ax
ret
.p2align 4
h40: iretd
.p2align 4
h41: pushad
push ds
push es
mov ax,0x10
mov ds,ax
mov es,ax
mov al,0x20
out 0x20,al
inc dword ptr [0x3100]
pop es
pop ds
popad
iretd
go:
mov dword ptr [0x3000],0x1234
mov word ptr [0x3004],0x10
mov al,1
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
dec ecx
jnz 1b
mov al,2
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
mov ds,ax
dec ecx
jnz 1b
mov al,3
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
mov es,ax
dec ecx
jnz 1b
mov al,4
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
push ds
pop ds
dec ecx
jnz 1b
mov al,5
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
push eax
pop eax
dec ecx
jnz 1b
mov al,6
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
les ebx,[0x3000]
dec ecx
jnz 1b
mov al,7
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
mov ds,ax
mov edx,[0x3000]
dec ecx
jnz 1b
mov al,8
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
mov ds,ax
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
dec ecx
jnz 1b
mov al,9
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
add edx,ebx
dec ecx
jnz 1b
mov al,10
out 0x80,al
mov ax,ds
mov ecx,20
.p2align 4
1:
mov ax,ds
dec ecx
jnz 1b
mov al,11
out 0x80,al


        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
