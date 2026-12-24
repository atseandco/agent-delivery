## Database

- Locks: rows or tables taken in another order than elsewhere in the code, or held during a call to an outside service.
- Transactions: writes that must succeed together and do not; a value read, then written, that another session changes between.
- A migration on a table that is full: a long exclusive lock, a rewrite, a constraint or a `not null` that existing rows break;
  one that the version still running cannot live with.
- Row level security: a new table without it, a policy that lets another customer's rows through, a role that bypasses it.
- An index that a new query or a foreign key needs; a query without a bound, or one more for each row.

Name the two sessions, or the rows, that show the defect.
Not a finding: an index for a table that stays small; a lock on a table created in the same migration.
