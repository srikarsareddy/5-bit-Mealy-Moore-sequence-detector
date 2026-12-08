# 5-bit Mealy and Moore sequence detector

This circuit watches a serial input for **10110**. Both detectors accept one bit per rising edge when `din_valid` is high. The question that exposed a difference was simple: **if overlap is turned off when a match finishes, can turning it on during the following gap change that match?**

The original Moore detector could reuse the final **10** anyway. Saving the overlap setting on the matching edge fixed it. Across **4,152 sampled clocks per revision**, the sliding-window checker found **10 Moore mismatches before the change and zero afterward**. Mealy had zero in both runs. [Measured results](results/summary.csv)

```mermaid
flowchart LR
    I["din + din_valid"] --> M["Mealy: 5 prefix states"]
    I --> S["Moore: 6 states including MATCH"]
    O["ovlp_en at match"] --> M
    O --> L["Saved overlap bit"]
    L --> S
    M --> A["Mealy output"]
    S --> B["Moore output"]
    I -. accepted bits .-> R["Bench: sliding 5-bit window"]
    R --> C["Compare both outputs"]
    A --> C
    B --> C
```

## Run it

From a full Git clone in Linux or WSL, with Verilator (tested on 5.032), Python 3, GNU Make and a C++ compiler:

```bash
make test
```

Expected summary:

```text
original: 4152 sampled clocks, 10 mismatches
fixed: 4152 sampled clocks, 0 mismatches
```

The script retrieves the original RTL from commit `96b4c6d` using local Git history. It compiles both revisions with the same testbench, checks the first baseline failure, requires a clean revised run and regenerates both figures and CSVs. To inspect individual clock edges, open `gtkwave build/original.vcd` or `gtkwave build/fixed.vcd`. Add `din`, `din_valid`, `ovlp_en`, `moore_out` and `exp_moore` under `tb_seq_det_10110` and zoom to 350–460 ns.

## Why two FSMs?

Mealy can signal a match while the final zero is present, before the accepting edge. Moore enters its match state at that edge and the output becomes visible after the state update. In this bench the outputs are sampled one nanosecond before each rising edge, so Moore appears one sample later. If input stalls in the match state, Moore stays high. Counting every high clock as a new match would double-count it.

With overlap enabled the suffix **10** can start the next match. On `1011011010110` the matches end at accepted bits **5, 8 and 13**. Disabling overlap gives **5 and 13**. Both FSMs can still accept one valid bit on every clock. This graph measures detection count on that particular stream.

![Cumulative detections versus accepted bits](results/matches.svg)

## The failing case

The first five valid bits are `10110`, with overlap disabled. During two invalid clocks the mode changes to enabled. The next three valid bits are `110`. They cannot form a fresh five-bit match by themselves.

![Sampled waveform of the original false match and corrected Moore output](results/mode-switch.svg)

At **394 ns**, the last zero of the first match is present. At **424 ns**, the first bit after the gap arrives. The original Moore FSM consults the *current* mode when leaving its match state and treats that bit as the third bit of a new prefix, `101`. At **454 ns** its output is high while the reference expects zero. The revised RTL stores `ovlp_en` on the edge that accepted the original match. The reverse mode change also matters: it used to discard a legitimate overlapping match. [Samples behind the waveform](results/mode-switch.csv)

## Verification plan and results

The reference shifts only valid bits into a five-bit window and clears its history after a non-overlapping match. Its Moore expectation holds during invalid clocks. Stimulus changes on falling edges. The bench checks both outputs before the next rising edge, including during stalls.

| Test IDs | Stimulus | What the check caught |
|---|---|---|
| 0, 1 | Same 13 bits with mode held low, then high | Both revisions produced the expected two and three matches. |
| 2, 3 | Flip mode in both directions during a gap after a match | Original Moore had one wrong sample per direction. Revised Moore had zero. |
| 4, 5 | Reset after prefix 1011; send zero, then 4,096 deterministic LFSR steps and an idle sample | Original Moore had eight more mismatching samples. Revised Moore had zero. Seed is 0xACE1. |

The baseline runs with simulator assertions disabled so the scoreboard can count every mismatch. The revised run also enables assertions for the Mealy-to-Moore timing relationship and Mealy valid qualification. The Verilator target uses the scoreboard for pass/fail; it does not collect the optional covergroup in the SV bench.

## Trade-offs and limits

The fix costs one RTL storage bit on the Moore side. The interface still accepts one valid bit per clock. The change makes both FSMs agree on *when* the overlap decision takes effect. A consumer using the Moore output must account for its held level across stalls. The 10 ns simulated clock is test stimulus. Area, maximum frequency and power have not been measured. One seeded stream and the directed cases give reproducible evidence, not exhaustive state-space proof.

[Detector RTL](rtl/seq_det_10110.sv) · [Self-checking testbench](tb/tb_seq_det_10110.sv) · [Regression and graph generation](run.py)
