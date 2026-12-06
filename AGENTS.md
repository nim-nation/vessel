# vessel — agent notes

- vessel is the DI leaf. It knows nothing about HTTP, SQL or handlers.
- `Result[T, DepError]` is the dependency result. The specialized `map` is local
  to vessel; generic Result composition lives in tide.
- `Resolver.need` is for wiring that must succeed; use `Graph.seal` to validate
  singletons at startup.
- `bind` is a Nimony keyword, so the request-scoped binding proc is
  `bindLocal`.
- `LocalKey[T]` is request-scoped context (a view adapter, the current user,
  a tenant), not a graph provider. `bindLocal` writes into the current
  scope; `local` walks the parent chain and returns `Result`. `Unbound` is an
  expected outcome when the middleware that binds is missing. Do not turn
  these into services or add HTTP policy here.
- Do not add HTTP policy, fault rendering or database concerns here.
