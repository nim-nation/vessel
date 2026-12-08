version       = "0.1.0"
author        = "nim-nation"
description   = "Typed dependency injection for Nimony: opaque keys, scopes and seal-time validation"
license       = "MIT"
srcDir        = "src"

# The kernel is a leaf: it depends on std/result only. HTTP, SQL and glue
# belong to packages above it.
requires "nim >= 0.6.5"
