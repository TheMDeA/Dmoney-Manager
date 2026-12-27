## [3.3.2] - 2026-12-27

### Bug Fixes
- **Fixed false sync conflicts on self-pushed rows**: stripped the unified-pull routing key (`table_name`) before applying pulled rows and added `table_name` to `_ignoredKeys` in `SyncPullService`, stopping `pullAllKeyset` from flagging newly created or edited transactions and keywords as conflicts when echoed back on the same sync.
