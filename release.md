## [3.2.8] - 2026-12-27

### UI / UX & Performance
- **Pinned Home header & smooth scroll transitions**: pinned the Home header at the top like the other tabs, and added scroll-aware soft header shadows (`PinnedHeaderSurface`) plus a subtle 14px top scroll-edge fade (`ScrollEdgeFade`) across Home, Wallets, Stats, Budgets, and Settings.
- **Refined navbar, ringed FAB, & tactile date pills**: added a soft upward shadow to the docked bottom navigation bar, a surface ring with accent-tinted soft glow to the `+` FAB, a sleeker active tab pill, and rounded tactile pill containers around `< Dec 2026 >` on Stats, Calendar, and Transactions.
- **Compact Calendar cell notation**: formatted Calendar day-cell figures with compact notation (`10.8M` / `10,8jt`, `471k`, `10.5k`) for cleaner at-a-glance readability.
- **Smooth Settings scrolling**: added a `blur` flag to `GlassCard` and disabled per-card `BackdropFilter` blur inside Settings' scrollable list to eliminate GPU blur jank during scrolling.
