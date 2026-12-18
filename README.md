# UART Transmitter/Receiver - RTL Design & Verification (Verilog / SystemVerilog)

Synchronous UART (8 data bits, no parity, 1 stop bit, LSB first) with FSM-based control,
a configurable baud-rate generator and **16x oversampling**, verified with a self-checking SystemVerilog testbench.

## Specification
| Item | Value |
|---|---|
| Frame | 1 start, 8 data (LSB first), 1 stop, no parity |
| Defaults | `CLK_FREQ = 7372800`, `BAUD = 115200` (override via parameters) |
| Baud generator | tick every `CLK_FREQ / (BAUD*16)` clocks (16x oversampling) |
| TX | FSM: IDLE -> SYNC -> START -> DATA -> STOP; `tx_start` = 1-clock pulse, `tx_busy` high during a frame |
| RX | 2-FF synchroniser, start-bit detection, mid-bit sampling (tick 8 of start bit, then every 16 ticks), `rx_valid` pulse + `frame_err` |

Files: `rtl/uart.v` (baud_gen, uart_tx, uart_rx, uart_top), `tb/tb_uart.sv`.

## Test plan
| # | Test | Check |
|---|---|---|
| 1 | Directed bytes 00, FF, 55, AA, A5, 01, 80 | received == sent |
| 2 | Framing error (stop bit forced low) | `frame_err = 1`, receiver recovers for next bytes |
| 3 | 50 seeded-random bytes with random idle gaps | scoreboard: every byte matches |
| 4 | Back-to-back transmission | no lost/duplicated bytes |
| 5 | Coverage counters | every data bit seen as 0 and 1; 00/FF/55/AA seen; frame error seen |

Scoreboard + coverage are implemented with plain SystemVerilog/Verilog counters so the testbench runs on free tools (Icarus).

## How to run
```
iverilog -g2012 -o sim rtl/uart.v tb/tb_uart.sv
vvp sim
gtkwave uart.vcd        # optional: view waveforms
```

## Results
Paste your simulation output here (it should end with `RESULT: PASS`):

```
VCD info: dumpfile uart.vcd opened for output.
---- directed tests ----
---- framing-error test ----
---- 50 random bytes ----
=====================================
 Bytes sent             : 59
 Bytes received OK      : 59
 Framing errors caught  : 1 (expected 1)
 Errors                 : 0
 Coverage: bits seen 0  : 11111111
 Coverage: bits seen 1  : 11111111
 Coverage: 00=1 FF=1 55=1 AA=1 frame_err=1
 RESULT: PASS
=====================================
tb/tb_uart.sv:181: $finish called at 5397487213 (1ps)

```
![waveform] (waveform.png)
Add a waveform screenshot (e.g. `docs/waveform.png`) showing `tx_serial` and `rx_valid`.
