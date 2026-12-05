import std/[syncio, result]
import vessel
import ./harness

{.feature: "assumeSync".}

# A Scoped override is visible from every child, not just the root.
var g = newGraph()
let kScoped = g.provide(Scoped, "scoped", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](1))
let kTransient = g.provide(Transient, "transient", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](2))
case seal(g)
of Ok(_): discard
of Err(e): check(false, "seal failed: " & $e)

let a = child(resolver(g))
let b = child(resolver(g))
eqInt(a.get(kScoped).get(-1), 1, "scoped before override")
g.override(kScoped, 99)
eqInt(a.get(kScoped).get(-1), 99, "scoped override from child a")
eqInt(b.get(kScoped).get(-1), 99, "scoped override from child b")
eqInt(resolver(g).get(kScoped).get(-1), 99, "scoped override from root")

# Override wins over Transient and is stable.
g.override(kTransient, 7)
eqInt(a.get(kTransient).get(-1), 7, "transient override first")
eqInt(a.get(kTransient).get(-1), 7, "transient override second")

# Overriding a Singleton before seal avoids building it.
var g2 = newGraph()
var built = 0
let kSingleton = g2.provide(Singleton, "singleton", proc (r: Resolver): Result[int, DepError] =
  inc built
  ok[int, DepError](10))
g2.override(kSingleton, 42)
case seal(g2)
of Ok(_):
  eqInt(built, 0, "overridden singleton is not built at seal")
  eqInt(resolver(g2).get(kSingleton).get(-1), 42, "overridden singleton value")
of Err(e): check(false, "seal failed: " & $e)

finish()
