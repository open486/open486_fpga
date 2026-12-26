# Where the LUTs go (audit of 26 Dec 2026)

Build ck_M100F1 (100 MHz, both cards, CD audio, floppy), routed: 55,103 of 63,400 LUTs, 15,499 of 15,850 slices (82 % of the used
slices are completely full), 132.5 of 135 block RAMs, 42 of 240 DSPs. All live RTL was read against the netlist. Vivado moves logic over
module borders, so the parts are counted by the signal they compute; "~" = estimate. Tools: `core3-work/runs/lutaudit/` (`grp.py`: LUTs by
signal, `measure.sh`: synthesis + opt_design of a source tree, 6 minutes, `hd.py`: two of them compared).

| Feature | LUTs | Of which |
|---|---|---|
| **Processor, without the FPU** | ~23,900 | |
| memory unit | 7,450 | load data of 4 ways 1,520; misses and page walks 1,140; TLB 900; jump predictor 725; code cache 720; fetch FIFO 510; next fetch address 295; code modification tracking 345; cache write port 390; write buffer 210 |
| decoder | 4,590 | micro-op queue 240, its input 1,560; length, operands, addresses ~2,340; jump adder 100; microcode output 220 |
| execution, fast | 1,930 | ALU and results 590; flags 350; protection checks 350; jump targets 130 |
| execution, slow unit | 2,460 | rare ALU 1,470; divider 470; multiplier 265 |
| registers | ~1,900 | 4 read ports ~1,000; restart checkpoint 370; write side 270 |
| store queue, segment limits | 1,740 | compares 180; limit check 160 |
| commit 1,250, fetch 1,030, addresses 830, I/O port unit 515 | 3,625 | |
| **FPU** (without ~1,200 of register logic placed in it) | ~9,050 | add / multiply 3,625; control 3,290; divider 890; sequencer and classes 860; interface 420 |
| **Disk, CD, CD audio, floppy** | 5,730 | CD audio 1,085; hard disk registers and commands 780; data word 650; SD card engine 520; CD tracks 420; card address 345; CD commands 300; BIOS port 295; CD block sizes 290; read limit, SD clock 290; ring 270; CD extents 220; packet 215; floppy ~150 |
| **DDR3 controller** (LiteDRAM) | 1,860 | write alignment 280; read alignment 255; banks 550; commands 240 |
| **DDR3 bridge + L2 control** 1,455, start-up 380, port 60 | 1,895 | |
| **Video** | 3,680 | VGA 1,570; 2D accelerator 1,240; high resolution output 605 (its cursor 150); SVGA registers 265 |
| **Sound** | 2,190 | Sound Blaster 1,310 (transfer counters 175, volume 120, LEDs 120); OPL3 880 |
| **USB** | 1,360 | two hosts 945; keyboard 340; mouse 75 |
| **PC chips** | 1,720 | timer 520; interrupt controllers 200 and their own bus adapter 190; I/O adapter 265; DMA 245; clock 220; keyboard controller 80 |
| **Network** 710, on-screen text 310, disc menu 520, flash 185, menu key 175, boot 190, game port 95 | 2,195 | |

Not in the FPGA, 0 LUTs: core 2 and its caches (cpu/core2, cpu_*.v), fpu.v, fpu3.v, c3_dbg*, c3_why, dbg_snap, tf_report, avm_cross and the `ifdef`s
for them. They are still the reference of some simulations (sim/core_alu, ide_eq, fpu tests).

## Leftovers that did cost LUTs, and other savings (synthesis + opt_design, same build)

| Batch | LUTs | Saved | What |
|---|---|---|---|
| before | 55,633 | | |
| 1 | 54,363 | 1,270 | the interrupt controller's separate bus adapter (from when the CPU had its own clock); the disk's settable first block and SD clock divider; CD packet bytes; CRC7 a bit at a time; volume and OPL3 sums in DSPs; LED timers; key bits per channel; tick dividers |
| 2 | 52,381 | 1,982 | the slow unit's ALU without the fast ALU's operations (c3_slowalu.v: 898); the FPU's unused load operation; LiteDRAM's write alignment and phases, which our start-up never changes (348); the restart checkpoint taken from the registers |
| 3 | 52,248 | 133 | jump targets in a RAM of their own; read data turned once; an 8-bit line adder (it also shortens paths: the worst estimate before placement went from -1.16 to -0.51 ns, all batches) |
