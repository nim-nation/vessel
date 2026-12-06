## vessel — the injection kernel.
##
## Independent of HTTP, sockets and frameworks: it depends only on
## std/result. A CLI, a worker or a test can use the same graph a server uses.
##
## A Key[T] is unforgeable: its index is private and only provide() can
## create one. That is the whole type-safety argument for the erased storage:
## the factory at key.idx was built from provide[T], so casting the cell
## back to CellBox[T] is sound by construction. No RTTI, no "of" check.
##
## A LocalKey[T] follows the same rule for request-scoped context. It is not
## registered in a graph; bindLocal()/local() move the value through the
## resolver chain.

import std/[result, strutils, assertions]

{.feature: "assumeSync".}   # graph and local ids are minted before threads start

type
  Lifetime* = enum
    Singleton   ## one per graph, built during seal()
    Scoped      ## one per child scope (request / unit of work)
    Transient   ## a fresh value on every resolution

  DepErrorKind* = enum
    Missing, Cycle, Failed, Expired
    Unbound     ## a LocalKey with no value bound in this resolver chain

  DepError* = object
    ## Why a resolution failed. Expected errors are values, never exceptions.
    case kind*: DepErrorKind
    of Missing:
      key*: string
      neededBy*: string
    of Cycle:
      path*: seq[string]
    of Failed:
      detail*: string
    of Expired:
      discard
    of Unbound:
      binding*: string

  Make*[T] = proc (r: Resolver): Result[T, DepError] {.closure.}
    ## A factory. It receives the resolver so it can ask for its own
    ## dependencies; that is what makes cycles detectable.

  Key*[T] = object
    ## A typed, unforgeable handle. idx and name are private: the only
    ## way to obtain one is provide() / value().
    idx: int
    gid: int
    life: Lifetime
    name: string

  LocalKey*[T] = object
    ## A typed, unforgeable handle for request-scoped context: the current
    ## user, a tenant, the view adapter. It is not registered in a graph;
    ## localKey() is the only constructor and bindLocal()/local() carry the
    ## value through the resolver chain.
    id: int
    name: string

  Cell = ref object of RootObj
    built: bool
  CellBox[T] = ref object of Cell
    v: T

  LocalCell = ref object of RootObj
    built: bool
  LocalBox[T] = ref object of LocalCell
    v: T

  Factory = ref object
    name: string
    life: Lifetime
    build: proc (r: Resolver): Result[Cell, DepError] {.closure.}

  Scope = ref object
    entries: seq[Cell]
    locals: seq[LocalCell]
    parent: Scope

  GraphObj = object
    gid: int
    sealed: bool
    factories: seq[Factory]
    overrides: seq[Cell]
    root: Scope

  Graph* = ref GraphObj
    ## The graph's shape. Providers are added before seal(); after that the
    ## shape is fixed and only values are built.

  Resolver* = ref object
    ## A *view* over a scope chain. Never a "var Scope": the borrow checker
    ## would reject handing the same scope to a handler that also mutates it.
    graph: Graph
    scope: Scope
    building: seq[int]
    sealing: bool

# ---------------------------------------------------------------- errors --

proc missing*(key, neededBy: string): DepError =
  DepError(kind: Missing, key: key, neededBy: neededBy)

proc cycle*(path: seq[string]): DepError =
  DepError(kind: Cycle, path: path)

proc failed*(detail: string): DepError =
  DepError(kind: Failed, detail: detail)

proc unbound*(key: string): DepError =
  DepError(kind: Unbound, binding: key)

proc `$`*(e: DepError): string =
  case e.kind
  of Missing:
    result = "missing dependency '" & e.key & "' needed by '" & e.neededBy & "'"
  of Cycle:
    result = "dependency cycle: " & e.path.join(" -> ")
  of Failed:
    result = "dependency failed: " & e.detail
  of Expired:
    result = "dependency expired"
  of Unbound:
    result = "local binding '" & e.binding & "' is not bound in this scope"

# ---------------------------------------------------------------- graph --

var nextGraphId = 1
var nextLocalId = 0

proc newGraph*(): Graph =
  result = Graph(gid: nextGraphId, sealed: false, factories: @[],
                 overrides: @[], root: Scope(entries: @[], locals: @[]))
  inc nextGraphId

proc localKey*[T](name: string): LocalKey[T] =
  ## Mint a request-scoped binding handle. The id is private, so the cast in
  ## local() is sound exactly like Key's: only this proc can create one.
  ## Mint keys at module init (or wiring), before threads start; the counter
  ## is not synchronized.
  result = LocalKey[T](id: nextLocalId, name: name)
  inc nextLocalId

proc ensure(s: Scope; n: int) =
  # Nimony refs are non-nil by default, so a seq cannot be grown with nil
  # holes. An empty Cell is the "not built yet" marker instead.
  while s.entries.len < n:
    s.entries.add Cell()

proc ensureLocal(s: Scope; n: int) =
  while s.locals.len < n:
    s.locals.add LocalCell()

proc provide*[T](g: Graph; life: Lifetime; name: string; make: Make[T]): Key[T] =
  ## Register a factory. The returned key is the only handle to it.
  ## Registration is closed once seal() succeeds: a late provider is a
  ## wiring bug, not a feature.
  if g.sealed:
    raiseAssert("vessel: cannot register a provider after seal()")
  let idx = g.factories.len
  let f = Factory(
    name: name,
    life: life,
    build: proc (r: Resolver): Result[Cell, DepError] {.closure.} =
      case make(r)
      of Ok(v):
        result = ok[Cell, DepError](Cell(CellBox[T](v: v, built: true)))
      of Err(e):
        result = err[Cell, DepError](e))
  g.factories.add f
  result = Key[T](idx: idx, gid: g.gid, life: life, name: name)

proc value*[T](g: Graph; life: Lifetime; name: string; v: T): Key[T] =
  ## Register an already-built value. The common case for config and clocks.
  result = g.provide(life, name, proc (r: Resolver): Result[T, DepError] {.closure.} =
    ok[T, DepError](v))

proc resolver*(g: Graph): Resolver =
  Resolver(graph: g, scope: g.root, building: @[], sealing: false)

proc child*(r: Resolver): Resolver =
  ## A child scope. Scoped entries live here; Singleton entries still
  ## come from the root.
  Resolver(graph: r.graph,
           scope: Scope(entries: @[], locals: @[], parent: r.scope),
           building: @[], sealing: false)

# -------------------------------------------------------------- resolve --

proc get*[T](r: Resolver; k: Key[T]): Result[T, DepError] =
  if k.gid != r.graph.gid:
    return err[T, DepError](missing(k.name, "another graph"))
  if k.idx < 0 or k.idx >= r.graph.factories.len:
    return err[T, DepError](missing(k.name, "this graph"))

  # An override is a pinned value: it wins over the registered lifetime.
  if k.idx < r.graph.overrides.len and r.graph.overrides[k.idx].built:
    return ok[T, DepError](cast[CellBox[T]](r.graph.overrides[k.idx]).v)

  let f = r.graph.factories[k.idx]
  let target = if f.life == Scoped: r.scope else: r.graph.root
  target.ensure(k.idx + 1)

  if f.life != Transient and target.entries[k.idx].built:
    return ok[T, DepError](cast[CellBox[T]](target.entries[k.idx]).v)

  if r.sealing and f.life == Scoped:
    return err[T, DepError](failed(
      "scoped dependency '" & k.name & "' is required while sealing; " &
      "a singleton cannot depend on a scoped value"))

  var bi = 0
  while bi < r.building.len:
    if r.building[bi] == k.idx:
      var path: seq[string] = @[]
      var pi = 0
      while pi < r.building.len:
        path.add r.graph.factories[r.building[pi]].name
        inc pi
      path.add k.name
      return err[T, DepError](cycle(path))
    inc bi

  r.building.add k.idx
  let built = f.build(r)
  r.building.setLen(r.building.len - 1)

  case built
  of Ok(cell):
    if f.life != Transient:
      target.entries[k.idx] = cell
    result = ok[T, DepError](cast[CellBox[T]](cell).v)
  of Err(e):
    result = err[T, DepError](e)

proc need*[T](r: Resolver; k: Key[T]): T {.raises.} =
  ## Resolve or die. A failure here is a wiring bug, not a request outcome.
  case r.get(k)
  of Ok(v): result = v
  of Err(e): raise BugError

proc need*[T, E](r: Result[T, E]): T {.raises.} =
  ## Unwrap a Result or die. For wiring errors, not request outcomes.
  case r
  of Ok(v): result = v
  of Err(e): raise BugError

# ------------------------------------------------------- local context --

proc bindLocal*[T](r: Resolver; k: LocalKey[T]; v: T) =
  ## Bind a value into this resolver's scope. Children see it; a binding in
  ## a child shadows it for that child only. This is request context (the
  ## view adapter, the current user), not a graph service: no seal, no
  ## factory, no lifetime.
  r.scope.ensureLocal(k.id + 1)
  r.scope.locals[k.id] = LocalCell(LocalBox[T](v: v, built: true))

proc local*[T](r: Resolver; k: LocalKey[T]): Result[T, DepError] =
  ## Read a request-scoped binding, walking the scope chain. A missing
  ## binding is an expected outcome (the middleware was not mounted), so it
  ## is an Err, not a crash.
  var s = r.scope
  while s != nil:
    if k.id >= 0 and k.id < s.locals.len and s.locals[k.id].built:
      return ok[T, DepError](cast[LocalBox[T]](s.locals[k.id]).v)
    s = s.parent
  result = err[T, DepError](unbound(k.name))

proc override*[T](g: Graph; k: Key[T]; v: T) =
  ## Test seam: pin a key's value without touching the handler. The value
  ## wins over the registered lifetime, so it works for Scoped and Transient
  ## keys too.
  if k.gid != g.gid:
    raiseAssert("vessel: cannot override a key from another graph")
  while g.overrides.len < k.idx + 1:
    g.overrides.add Cell()
  g.overrides[k.idx] = Cell(CellBox[T](v: v, built: true))

proc map*[T, U](r: Result[T, DepError]; f: proc (v: T): U {.closure.}): Result[U, DepError] =
  case r
  of Ok(v): result = ok[U, DepError](f(v))
  of Err(e): result = err[U, DepError](e)

# ----------------------------------------------------------------- seal --

proc seal*(g: Graph): Result[Graph, DepError] =
  ## Build every Singleton now, so a missing key or a cycle fails at
  ## startup instead of at 3am. Scoped entries are checked when a child
  ## scope resolves them. Idempotent: sealing a sealed graph is a no-op.
  if g.sealed:
    return ok[Graph, DepError](g)
  let r = g.resolver()
  r.sealing = true
  for i in 0 ..< g.factories.len:
    let f = g.factories[i]
    if f.life == Singleton:
      let overridden = i < g.overrides.len and g.overrides[i].built
      if not overridden:
        g.root.ensure(i + 1)
        if not g.root.entries[i].built:
          r.building.add i
          let built = f.build(r)
          r.building.setLen(r.building.len - 1)
          case built
          of Ok(cell):
            g.root.entries[i] = cell
          of Err(e):
            r.sealing = false
            return err[Graph, DepError](e)
  r.sealing = false
  g.sealed = true
  result = ok[Graph, DepError](g)

proc isSealed*(g: Graph): bool =
  ## Whether seal() has completed successfully.
  result = g.sealed

proc len*(g: Graph): int =
  ## Number of registered providers. Useful for the manifest and for tests.
  result = g.factories.len

proc nameOf*(g: Graph; i: int): string =
  result = g.factories[i].name

proc lifeOf*(g: Graph; i: int): Lifetime =
  result = g.factories[i].life
