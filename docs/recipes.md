# Runes Client Usage Guides

This document contains step-by-step guides for common tasks involving the `@dashkite/runes-client` module.

## How to store authentication tokens

A developer needs to safely persist authentication capabilities granted by a server so they can be reused for subsequent requests.

The `store` function decodes the capability token, validates its bound `identity`, `domain`, and `nonce`, and categorizes its grants by `identity` and `domain` inside `@dashkite/storage`.

1. Obtain a token (`rune`) and its `nonce` from an authentication server.
2. Call `store`, passing `{ rune, nonce }` (and optionally `{ identity, storage }`).
3. The client module decodes the base64 JSON64 payload and persists the deduplicated grants under `"runes:<identity>"`.

```coffeescript
import { store } from "@dashkite/runes-client"

credential = retrieveTokenFromServer()
store credential
```

## How to use a custom or file-backed `@dashkite/storage` adapter

In Node.js CLI or test environments, bind a dedicated `@dashkite/storage` adapter with `createClient`.

```coffeescript
import { openFileStorage } from "@dashkite/storage/file"
import { createClient } from "@dashkite/runes-client"

fileStore = await openFileStorage { path: "/path/to/.kite/credentials.json" }
client = createClient fileStore

client.store { rune, nonce }
await fileStore.flush()
```

## How to evaluate capabilities before initiating requests

A developer needs to determine whether the authenticated `identity` holds a grant to perform an action on a specific resource, avoiding unnecessary requests when unauthorized.

The `has` and `lookup` functions validate `identity`, prune expired tokens in storage, and match `domain`, `resource`, case-insensitive `method`, and optional static `bindings`.

```coffeescript
import { has, lookup } from "@dashkite/runes-client"

query =
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "GET"
  bindings: { workspace: "acme" }

if has query
  result = lookup query
  makeRequest result.credential
```

## How to verify specific capability grants directly

The `hasGrant` function decodes an isolated Base64 `rune` string and verifies its identity binding, expiration, domain, resource, method, and static bindings without touching storage.

```coffeescript
import { hasGrant } from "@dashkite/runes-client"

isValid = hasGrant tokenString,
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "get"
```

## How to clean up credentials on revocation or disconnect

Use `remove` to delete a specific `{ rune, nonce }`, `removeBound` to purge zero-resolver grants, and `clear` on session disconnect.

```coffeescript
import { remove, removeBound, clear } from "@dashkite/runes-client"

identity = "alice@acme.org"
domain = "api.dashkite.io"

# Remove a specific revoked token
remove { identity, domain, rune: "...", nonce: "..." }

# Remove zero-resolver bound grants while preserving resolver-backed grants
removeBound { identity, domain }

# Remove a single domain or all credentials for an identity on disconnect
clear { identity, domain }
clear { identity }
```
