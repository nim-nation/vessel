# vessel — agent notes

- vessel is the DI leaf. It knows nothing about HTTP, SQL or handlers.
- `Result[T, DepError]` is the dependency result. The specialized `map` is local
  to vessel; generic Result composition lives in tide.
- `Resolver.need` is for wiring that must succeed; use `Graph.seal` to validate
  singletons at startup.
- Do not add HTTP policy, fault rendering or database concerns here.
