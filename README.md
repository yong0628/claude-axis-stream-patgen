# AXI4-Stream Pattern Generator + Checker (SystemVerilog)

64-bit AXI4-Stream pattern generator and self-checking receiver with an
independent end-to-end checksum.

## Packet format (256 beats)

| Beat | TDATA |
|------|-------|
| 0 (header) | `{total_len_beats[63:32], pkt_seq[31:0]}` (total_len = 256) |
| 1..254 (payload) | `{PRBS31[63:32], INCR[31:0]}` |
| 255 (checksum) | 64-bit wrap-around sum of beats 0..254 |

- TUSER = packet sequence number [7:0]
- TKEEP: all ones, except the checksum beat which honors `tail_bytes`
- TLAST on the checksum beat

## Features

- Random idle cycles inside packets (`gap_beat_en`) and between packets
  (`gap_pkt_en`, gap = `rnd & gap_pkt_mask`)
- Random TREADY on the checker (`rand_rdy_en`, `rdy_thresh`)
- Error injection: DATA / LAST / USER / KEEP, periodic or single-shot
- Error counter (`err_cnt`), packet counter (`pkt_cnt`), sticky error bits,
  first-error snapshot, per-cycle error event for reporting
- End-to-end checksum failure counter (`rx_csum_fail_cnt`)
- AXI stability (protocol) check on TVALID/TREADY

## Files

| File | Description |
|------|-------------|
| `axis_pat_pkg.sv` | Types, constants, PRBS / header / keep helper functions |
| `axis_pattern_gen.sv` | Pattern generator (master) |
| `axis_pattern_chk.sv` | Checker (slave) with random TREADY |
| `tb_axis_pat.sv` | VCS testbench, 8 test cases |

## Run (VCS)

```bash
vcs -full64 -sverilog -timescale=1ns/1ps +v2k \
    -debug_access+all -kdb -lca \
    axis_pat_pkg.sv axis_pattern_gen.sv axis_pattern_chk.sv tb_axis_pat.sv \
    -o simv
./simv -l sim.log
```

Add `+define+FSDB` to dump waveforms (requires Verdi PLI).

## Status

Not yet compiled or simulated in this repo. Report VCS compile/sim logs
if anything fails.
