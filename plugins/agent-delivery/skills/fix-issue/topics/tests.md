## Tests

- What each test really proves: would it fail if the behaviour it names were broken? Look for an assertion that is always true,
  one that is never reached, one on a double instead of the code, an expected value computed as the code computes it.
- A case that the change needs and no test covers: a refusal, a limit, an empty or repeated input, a failure on the way.
- A test that depends on the time, the time zone, the order of the tests, the network, or a wait of fixed length.
- An assertion made weaker so that the change passes.

Name the defect that would go through.
Not a finding: a coverage figure; a case that another test of the repository covers, which you looked for; the style or the name
of a test; code whose behaviour the change leaves as it was.
