## [3.2.9] - 2026-12-27

### UI / UX & Performance
- **Transparent scroll header**: kept `PinnedHeaderSurface` transparent on scroll so headers preserve their natural `AmbientGlow` background instead of turning white, while rendering the hairline and subtle downward shadow strictly below the header edge.
- **Rounded bottom navbar**: rounded the top-left and top-right corners (`24px`) of the docked `BottomAppBar` with a matching curved soft upward shadow.
- **Pinned date header shadow**: added a soft downward shadow to pinned date headers in `GroupedTransactionList` only while pinned and unobstructed (`state.isPinned && state.scrollPercentage == 0.0`) so adjacent dates never overlap shadows.
- **Smooth scrolling app-wide**: changed `GlassCard.blur` to `false` by default, removing per-card `BackdropFilter` GPU blur passes during scrolling on Stats, Budgets, Wallets, Paylater, and Home.
