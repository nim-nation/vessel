# vessel

Inyección de dependencias para **Nimony 0.6.4**. Es la versión standalone de
lo que antes vivía en stratus/dep: no conoce HTTP, SQL, sockets ni el
framework. Un CLI, un worker y un servidor usan el mismo grafo.

## Uso

    import std/result
    import vessel

    let g = newGraph()
    let kConfig = g.value(Singleton, "config", loadConfig())
    let kUsers = g.provide(Scoped, "users",
      proc (r: Resolver): Result[UserService, DepError] =
        ok[UserService, DepError](UserService(config: r.need(kConfig))))

    let r = resolver(g).child()   # scope de request
    let users = r.need(kUsers)    # fallar aca es bug de wiring, no un 404
    discard seal(g)               # valida singletons, ciclos y claves faltantes

## Qué garantiza

- **Key[T] es infalsificable.** El índice es privado; solo provide/value lo
  crean. El cast interno es seguro por construcción.
- **Lifetimes explícitos:** Singleton (uno por grafo), Scoped (uno por child)
  y Transient (uno por resolución).
- **seal() falla temprano:** ciclos, claves faltantes y dependencias Scoped
  dentro de un Singleton se detectan al arrancar, no a las 3am.
- **Registro cerrado:** después de seal() no se pueden agregar providers.
- **override para tests:** fija un valor para cualquier lifetime, incluidos
  Scoped y Transient, sin tocar handlers ni factories.
- **Sin reflexión, sin RTTI, sin auto-wiring.** Todo se cablea explícitamente.

## Límites

- No es thread-safe: el grafo se cablea y se sella antes de arrancar los
  threads. Cada lane/request usa su propio child.
- No hay lifecycle (close/dispose), health checks ni describe todavía.
- No hay LaneLocal: un lane es un scope de larga vida, no un lifetime del
  kernel.

## Dependencias

vessel es una hoja: solo std/result, std/strutils y std/assertions. stratus
depende de vessel; tide compone Result; breeze es la política que conoce
vessel + stratus + siphon.

## Tests

    cd vessel
    NIMONY=$HOME/Scripts/nimony/bin/nimony ./ci/check.sh
