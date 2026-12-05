## [3.0.9] - 2026-12-05

### Fixed
- Deleting a transaction (or other record) on Device B that was originally created on Device A now syncs the deletion to Supabase and removes it from Device A instead of dropping the delete locally.
