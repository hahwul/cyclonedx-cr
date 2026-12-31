# Local performance checks

With Crystal 1.22 or newer, from the repository root, build once and pass any subset of the tab-separated cases on standard input.

```sh
crystal build --release benchmarks/run.cr -o /tmp/measure
/tmp/measure < benchmarks/cases.tsv
head -n 10 benchmarks/cases.tsv | /tmp/measure
```

Columns are operation, fixture, scale and expected CRC32 of the result summary.
Omit the checksum when exploring a new input. The runner appends median nanoseconds
and GC-allocated bytes per operation over five warmed batches. Fixture generation
and checksumming are outside the timed region. Allocation counts are approximate
and exclude native allocations. They do not measure peak resident memory.

For comparisons build the same runner against both revisions with the same compiler
and dependencies, run on an idle machine and repeat noisy cases. Checksums flag
changes in the measured result and supplement the full spec suite.

Scale counts components. The four wire versions check serialized JSON and the audit workload checks violation paths and fields for 1.4. Synthetic values exercise gating independently of schema validation.

XML downgrade cases vary the target version and component contents. Scale counts sibling components. Each checksum covers the complete filtered document.
The chain workload filters through 1.6 and then 1.4.

Use `--fixed` to run exactly 100 operations per case in a single batch.
This mode reports the mean per operation and is intended for whole-process measurements.
Without that flag the runner uses warmed batches as described above.

Validation cases check validity plus the full ordered diagnostics for four schema versions and repeated checks of one 1.5 document. Scale counts top-level components.
