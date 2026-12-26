# nullglide: glide2x.dll for Windows 95 / 98 (docs/NULLGLIDE.md). mingw-w64, no C runtime, 486 code only.
CC = i686-w64-mingw32-gcc
CFLAGS = -O2 -march=i486 -mtune=i486 -ffast-math -fno-asynchronous-unwind-tables -fno-stack-protector -fno-builtin -Wall -Wno-attributes
LDFLAGS = -shared -nostdlib -s -Wl,-e,_DllMain@12,--subsystem,windows:4.0,--major-os-version,4,--minor-os-version,0 \
          -Wl,--disable-dynamicbase,--disable-nxcompat,--image-base,0x10000000,--no-insert-timestamp
all: glide2x.dll q2bench.exe check
stubs.h glide2x.def: mkstubs.py exports.txt nullglide.c
	python3 mkstubs.py
glide2x.dll: nullglide.c stubs.h glide2x.def Makefile
	$(CC) $(CFLAGS) -o $@ nullglide.c glide2x.def $(LDFLAGS) -lkernel32 -luser32
q2bench.exe: q2bench.c Makefile
	$(CC) $(CFLAGS) -o $@ q2bench.c -nostdlib -s -Wl,-e,_start@0,--subsystem,console:4.0,--major-os-version,4,--minor-os-version,0 \
	  -Wl,--disable-dynamicbase,--disable-nxcompat,--no-insert-timestamp -lkernel32
# the same exports as the real one, and nothing a 486 lacks
check: glide2x.dll q2bench.exe
	i686-w64-mingw32-objdump -p glide2x.dll | grep -oE '_(gr|gu|Conv)[A-Za-z0-9_]*@[0-9]+' | sort -u | diff - exports.txt
	! { i686-w64-mingw32-objdump -d glide2x.dll; i686-w64-mingw32-objdump -d q2bench.exe; } | grep -wE 'cmov[a-z]+|fcmov[a-z]*|fu?comip?|cpuid|rdtsc|[a-z]*(xmm|mm)[0-7]|cmpxchg8b|ud2|endbr32'
clean:
	rm -rf glide2x.dll stubs.h glide2x.def build
.PHONY: all check clean
# the check program, under Wine in its own prefix
test: glide2x.dll
	mkdir -p build && cp glide2x.dll build/ && $(CC) -O1 -o build/test.exe test.c
	cd build && export WINEPREFIX=$$PWD/wine WINEDEBUG=-all WINEDLLOVERRIDES='glide2x=n;mscoree,mshtml=' && NULLGLIDE=1 wine test.exe && NULLGLIDE=0 wine test.exe
benchtest: q2bench.exe glide2x.dll
	./benchtest.sh
.PHONY: test benchtest
