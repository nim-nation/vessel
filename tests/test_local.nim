import std/[syncio, result]
import vessel
import ./harness

{.feature: "assumeSync".}

# LocalKey is request context: bind() writes into a resolver scope, local()
# walks the chain. It is independent of the graph and of seal().

let kName = localKey[string]("name")
let kAlias = localKey[string]("alias")
let kCount = localKey[int]("count")

var g = newGraph()
let root = resolver(g)
let a = root.child()
let b = root.child()

# Unbound is an expected outcome, not a crash.
case a.local(kName)
of Ok(_): check(false, "unbound before bind")
of Err(e):
  check(e.kind == Unbound, "unbound kind")
  eqStr($e, "local binding 'name' is not bound in this scope", "unbound text")

# A binding belongs to the scope that received it.
a.bindLocal(kName, "ada")
eqStr(a.local(kName).get("?"), "ada", "bound value")
eqStr(root.local(kName).get("?"), "?", "binding is child-scoped")
eqStr(b.local(kName).get("?"), "?", "sibling is independent")

# Children see an ancestor binding; their own binding shadows it.
let a2 = a.child()
eqStr(a2.local(kName).get("?"), "ada", "grandchild sees ancestor")
a2.bindLocal(kName, "grace")
eqStr(a2.local(kName).get("?"), "grace", "child shadows parent")
eqStr(a.local(kName).get("?"), "ada", "parent keeps its binding")

# Rebinding replaces the value in that scope.
a.bindLocal(kName, "Ada")
eqStr(a.local(kName).get("?"), "Ada", "rebinding replaces")

# Keys of the same type are distinct, and a root binding reaches children.
root.bindLocal(kCount, 7)
eqInt(b.local(kCount).get(-1), 7, "child sees root binding")
eqStr(a.local(kAlias).get("?"), "?", "different string key is distinct")
b.bindLocal(kAlias, "other")
eqStr(b.local(kAlias).get("?"), "other", "distinct key bound")
eqStr(b.local(kName).get("?"), "?", "distinct key did not collide")
eqInt(b.local(kCount).get(-1), 7, "different type does not collide")

# Context is not graph registration: binding after seal is normal.
var g2 = newGraph()
case seal(g2)
of Ok(_): discard
of Err(e): check(false, "seal failed: " & $e)
let r2 = resolver(g2).child()
r2.bindLocal(kName, "after seal")
eqStr(r2.local(kName).get("?"), "after seal", "bind after seal")

finish()
