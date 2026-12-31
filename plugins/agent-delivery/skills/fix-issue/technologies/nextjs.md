package: next
documentation: dist/docs
from: 16.2

# Next.js: the choices that cost speed or security

An index, not a course. It says which question to answer, which page to open, and how to see the result. What the framework does is
said by the documentation of the installed version, never by this text nor from memory: open the page before you choose, and quote the lines
you rely on. The product's own rules, ceilings and commands are in its `CLAUDE.md` and `AGENTS.md`, which prevail.

In the plan, the part `Technology` answers each question below that the change touches: the choice, the page read, the lines relied on.
The others are named in one line, `not concerned`. A page is named by its path under the documentation directory, never by the machine's.

## 1. Server or client code
- Question: which components need the browser, and how low in the tree can that boundary be? What does each one receive from the server?
- Pages: `app/getting-started/server-and-client-components.md`, `app/api-reference/directives/use-client.md`
- Observe: list the files that the change puts on the client side, and what each brings with it; compare the page's scripts before and after.

## 2. Data and caching
- Question: for each read, who may see the result, how old may it be, and what makes it new again? Which reads can start together? Which caching
  model does the application's configuration select: read it before the page, since the two models do not share their rules.
- Pages: `app/getting-started/fetching-data.md`, `app/getting-started/caching.md`, `app/getting-started/revalidating.md`,
  `app/guides/caching-without-cache-components.md`
- Observe: the kind of each route in the output of the production build; the requests that one visit makes, and those that wait for another; after a
  write, what the next visit shows, to its author and to somebody else.

## 3. Streaming
- Question: what can be shown before the slowest read ends, and what does the person see meanwhile? What must be known before the answer
  begins, such as its status?
- Pages: `app/guides/streaming.md`, `app/api-reference/file-conventions/loading.md`
- Observe: slow one read down on purpose, and look at what appears first, and at what moves when the rest arrives.

## 4. Shipped JavaScript
- Question: what does this change add to what the browser downloads? Is a library needed there, whole, and at once?
- Pages: `app/guides/package-bundling.md`, `app/guides/lazy-loading.md`, `app/guides/scripts.md`
- Observe: the weight of the scripts of each page concerned, on a production build, before and after. A development build proves nothing about it.

## 5. Images and fonts
- Question: which image is the largest seen first, at which sizes is it shown, and is its place kept while it loads? Which fonts, weights and
  alphabets are really used?
- Pages: `app/getting-started/images.md`, `app/api-reference/components/image.md`, `app/getting-started/fonts.md`
- Observe: the files that a narrow and a wide screen download; whether the text or the page moves while they load.

## 6. Prefetching and navigation
- Question: which links are worth loading ahead, on a page that shows many? What does a visit cost the server when nobody follows them?
- Pages: `app/getting-started/linking-and-navigating.md`, `app/guides/prefetching.md`, `app/api-reference/components/link.md`
- Observe: on a production build, the requests that leave when the page is only looked at, then when a link is followed.

## 7. Access and input, in server actions and route handlers
- Question: who can call each one directly, without the page? Where does it check who calls, what that person may do to this very object, and
  the form of what it receives? What does it answer when it refuses?
- Pages: `app/guides/server-actions.md`, `app/guides/data-security.md`, `app/guides/authentication.md`,
  `app/getting-started/route-handlers.md`, `app/getting-started/proxy.md`
- Observe: a test that calls it without a session, one with another person's object, one with a malformed input. A check made only by the page or
  before the route is not one of these.

## 8. Data that stays on the server
- Question: what crosses to the browser: whole records, a secret, an internal error, a variable of the environment? Which module must never
  be loaded there, and what stops it?
- Pages: `app/guides/data-security.md`, `app/guides/environment-variables.md`, `app/getting-started/server-and-client-components.md`
- Observe: read the answer that the browser receives, not the screen: look in it for a field that the page does not show.

## 9. Errors of the running application
- Question: what does the person see when a read fails, when the object does not exist, when the session has ended? Who is told?
- Pages: `app/getting-started/error-handling.md`, `app/api-reference/file-conventions/error.md`,
  `app/api-reference/functions/not-found.md`, `app/guides/mcp.md`
- Observe: open each page concerned in the running application, and read the errors of the development server and those of the browser's console: a build
  that passes shows neither. Say in the pull request whether they were read.

## For the reviewers

Where to look in a change of Next.js code, beside the rest:

- The plan's part `Technology`: a question that the change touches and that has no answer; a choice whose quoted lines do not say what it claims.
- A client boundary higher than the interaction needs; a library that enters the browser's scripts for a small use.
- Reads that wait for one another without need; a cached result that depends on who asks; a write after which an old value is still shown.
- A server action or a route handler that relies on the page, or on a check made before the route, for who may call it.
- A whole record, a secret or an internal message passed to the browser.
- A failure, an absent object or an ended session that the page does not show.
- A claim of speed without a measure on a production build.

Name the page of the application, the request or the person that shows the defect. Not a finding: a preference between two forms that the
documentation gives for the same need; a measure that the product does not ask for.
