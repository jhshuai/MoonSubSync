# Changes

## 0.1.1

* Challenge one correspondence with `JointPlan::replacement` or the
  `replacement` command. Re-solving preserves the original constraints.
  Plans now retain a copy of the reference timing track for these queries.
* Build a self-contained browser studio with a Wasm-GC worker, visual
  comparison, per-cue review and checked SRT or WebVTT downloads.
* Add two real translation comparisons from Tears of Steel, release-mode
  testing and a benchmark for multi-cut alignment up to 10,000 cues.
* Use matching MoonBit and core 1.0.0-rc3. Document and plan types
  are opaque. Existing constructors and method signatures are unchanged.

## 0.1.0

Initial library and CLI release with joint alignment, drift correction,
diagnostics, companion transfer, repair and timing accuracy measurement.
