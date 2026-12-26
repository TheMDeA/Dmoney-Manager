## [3.2.3] - 2026-12-26

### Fixed
- **Restored double-tap category drill-down**: single-tapping a category row on **Stats** or **Structure** again highlights/toggles its donut slice, while double-tapping opens `TransactionsScreen` pre-filtered to that category and active date range.
- **Structure donut slice highlighting**: wrapped callout and center-readout overlays in `IgnorePointer`, expanded tapped slices while dimming unselected segments/callouts, and highlighted the matching category row below.
- **Donut center text overlap**: constrained the center readout width inside the inner hole with `FittedBox(fit: BoxFit.scaleDown)` on both **Structure** (`106px` inside `128px`) and **Stats** (`98px` inside `116px`) so large totals never overlap the ring.
