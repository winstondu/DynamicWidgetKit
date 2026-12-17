# Actions and scripts reference

Action steps, press addressing, the `actions.js` contract, capabilities and network limits. Read this before writing a control's action or any JavaScript.

- `@Set($k, expr)` and `@Reset($k)` for local state. `@Execute("fn", args?)` for logic, network, capabilities. `Action([...])` runs steps in order. Put all `@Execute` steps last. Only these steps are supported.
- `@Execute("toggle", {id: 2})` passes `ctx.args`. Keep arguments small and literal.
- A press uses a tree address stable for one revision and state shape. A control drawn by an `@Each` template is addressed by list position: if state changed after its entry was drawn, the host refuses the tap and reloads the timeline, so the second of two quick taps on different rows is lost. Other taps apply to the newest state, so quick repeats all count. Use `@Each` for display-only rows and rare taps. For rows tapped in bursts, declare a fixed number of slots as separate statements (`h1 = @Find($items, "id", 1)`, `row1 = h1 ? Pressable(..., @Execute("toggle", {id: 1})) : placeholder`).
- `function fn(ctx)` is a top-level global function, possibly async. It gets `ctx.state`, `ctx.args` and `ctx.now` (**milliseconds**), and returns the **whole** state object (or mutates `ctx.state`). Missing keys reset to defaults; undeclared keys fail.
- The context is fresh for every call: no globals survive. `new Date(ctx.now)` and `getTimezoneOffset()` use the device's time zone. Do not rely on `Intl` for the user's locale or hour cycle; it did not match the device in the widget. `ctx.now` is the tap or refresh time, which can be later than anything in state: bring state up to date first (roll over days, drop expired items), then apply the action.
- Each name in `permissions` becomes an awaited global taking one JSON value (`await location()`). `fetch(url)` is always a global. Fetch is a bodyless HTTPS GET to an exact declared host (port omitted or 443), with no URL credentials, mismatched Host header, redirects or cookies; the response must be under 512 KiB and complete within 8 s. A script run times out after 10 s. Handle failures by keeping prior data and setting a failure flag.
- Keep coordinates out of state and out of requests, because state is stored on disk and URLs reach third parties: resolve the nearest place locally and request it by ID.

