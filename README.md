# @dashkite/runes-client

*Authenticated capability storage and grant matching for HTTP*

[![Hippocratic License HL3-CORE](https://img.shields.io/static/v1?label=Hippocratic%20License&message=HL3-CORE&labelColor=5e2751&color=bc8c3d)](https://firstdonoharm.dev/version/3/0/core.html)

The `@dashkite/runes-client` module provides a client-side interface for managing capability-based authorization tokens (Runes) over `@dashkite/storage` across both browser applications and Node.js CLI/SDK clients. It indexes `{ rune, nonce }` credentials by bound `identity` and `domain`, evaluates grant matching without server-side policy engines, and enforces a strict fail-closed `identity` invariant.

## Features

- Persists capability credentials through `@dashkite/storage` (`localStorage`, in-memory stores, or file-backed Node.js adapters) under `"runes:<identity>"` keys.
- Enforces fail-closed `identity` validation (`UnboundIdentityError`) across every store, lookup, match, inspection, and cleanup operation.
- Selects the matching unexpired capability requiring the fewest dynamic resolvers (`numResolvers`), supporting `{ include }`, `{ exclude }`, array `resources`, case-insensitive HTTP methods, and static `grant.bindings` matching.
- Automatically prunes expired tokens on `lookup` and provides `clear` for atomic disconnect cleanup.
- Browser-safe (`node:*`-free) with zero server-side policy dependencies.

## Installation

Install the library using your package manager:

```bash
pnpm install @dashkite/runes-client
```

## Usage

```coffeescript
import { createMemoryStorage } from "@dashkite/storage/memory"
import { createClient, store, lookup, clear } from "@dashkite/runes-client"

# Store a capability token using the default @dashkite/storage adapter
store { rune, nonce }

# Query a capability for an upcoming request
result = lookup
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "get"

if result?
  { credential, resources } = result
  # attach credential to the request...

# Or bind a custom @dashkite/storage adapter (e.g. createMemoryStorage or openFileStorage)
client = createClient createMemoryStorage()
client.store { rune, nonce }
client.clear { identity: "alice@acme.org" }
```

## Other Resources

- [Usage Guides](docs/recipes.md)
- [API Reference](docs/reference.md)
- [Technical Notes](docs/technical-notes.md)
- [Testing Approach](docs/testing.md)
