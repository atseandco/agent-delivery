## Silent failures

- An error caught, then dropped or turned into an empty, default or successful result: the caller cannot tell it from a real one.
- A fallback, a retry or a default value that hides that the first way failed.
- A failure that only a log holds, when a person or a caller has to act on it; a log without what it takes to find the cause.
- A task not awaited, an exit code or a returned error not read, a partial result given as a whole one.
- A catch wider than the failure it expects.

Say which failure is lost, and who should have known of it.
Not a finding: a failure that a contract, a decision or a comment says to absorb; a cleanup whose failure changes nothing; a
boundary that answers with an error and records its cause.
