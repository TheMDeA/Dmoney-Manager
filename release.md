## [3.2.7] - 2026-12-27

### UI / UX Polish
- **Bottom navigation & FAB**: replaced the boxy rectangular active highlight with a subtle rounded pill around the active icon, hid the `+` FAB (and its notch) on Settings so it never obscures settings rows, and increased bottom scroll padding on Home and Budgets (`112px`).
- **Calendar readability**: scaled day-cell figures with `FittedBox(BoxFit.scaleDown)` + tabular numerals so million-rupiah amounts never truncate with `...`, and omitted the redundant 3rd (net) line on days that only have income or only have expenses.
- **Settings layout**: added scroll-aware hairline separation and viewport clipping below the `"Settings."` header so scrolled rows never collide with the title, and grouped every Settings section into matching rounded `GlassCard` containers.
- **Budgets & Stats consistency**: hid the duplicate header `"Add"` link on Budgets when the empty state is shown, wrapped the Debts preview list in a rounded `GlassCard`, and color-coded Stats `Overview` `Total` (`+` green / `-` red) to match Calendar and Averages.
