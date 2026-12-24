# Quality rules that this diff touches

A script listed what follows, without judging it: each changed file that holds quality rules, each added line that silences
a rule or takes a test out of the run, each test file deleted. Judge each entry, and say in `summary` which of these it is.
A loosening that the issue does not ask for, and that the code could avoid, is a blocking finding, a P1: a severity lowered, a
rule turned off or narrowed, a warning ignored, a test skipped or deleted while what it proved still has to hold. Tie it to the
decision that the rule enforces, or else to the requirement that a change passes the repository's rules as they stand. Its
criterion is the change to the code that makes the loosening useless.
Not a finding by itself: a suppression as narrow as its cause, with its reason beside it, as the repository already writes them;
a rule made stricter; a file changed for another purpose, such as a new project or package; a loosening that the issue or a
decision asks for; a test deleted with the behaviour it proved.
