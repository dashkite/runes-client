# Runes Client API Reference

This document provides the API reference for `@dashkite/runes-client`. The module exposes functions to validate bound identities, index JSON64 capability tokens in `@dashkite/storage`, match grants, and prune or clear stored credentials.

## Core Concepts

Every credential operation requires a valid, non-empty bound `identity` string (not `undefined`, `null`, non-string, empty, whitespace-only, or `"anonymous"` case-insensitively). Invalid or mismatched identities throw `UnboundIdentityError` immediately.

Credentials are stored under `"runes:<identity>"` in `@dashkite/storage`, partitioned by `domain` and deduplicated by `{ rune, nonce }`.

## UnboundIdentityError, isValidIdentity, requireIdentity

### UnboundIdentityError

Error subclass thrown whenever an operation receives a missing, empty, whitespace-only, non-string, `"anonymous"`, or mismatched `identity`.

### isValidIdentity

$isValidIdentity: identity \to boolean$

Returns `true` if `identity` is a non-empty string after trimming and is not `"anonymous"` (case-insensitive); returns `false` otherwise.

### requireIdentity

$requireIdentity: (identity, message?) \to string$

Validates `identity` via `isValidIdentity` and returns the trimmed string, or throws `UnboundIdentityError`.

## createClient

$createClient: storage? \to Client$

Creates a client instance `{ store, lookup, has, hasGrant, remove, removeBound, clear }` bound to the supplied `@dashkite/storage` adapter (defaulting to `@dashkite/storage`'s default `Storage`). Each method also accepts `{ storage }` in its `options` parameter to override the adapter per call.

```coffeescript
import { createMemoryStorage } from "@dashkite/storage/memory"
import { createClient } from "@dashkite/runes-client"

client = createClient createMemoryStorage()
```

## store

$store: (credential, options?) \to \emptyset$

Decodes `credential.rune` (`JSON64.decode`), validates `authorization.identity` with `requireIdentity`, validates non-empty `credential.nonce` and `authorization.domain`, and indexes the rune's grants under `"runes:<identity>"` by `domain` (deduplicating `{ rune, nonce }` pairs). If `credential.identity` or `options.identity` is supplied, it must be valid and match the decoded rune identity or `UnboundIdentityError` is thrown. Returns `null`.

```coffeescript
import { store } from "@dashkite/runes-client"

store { rune: "...", nonce: "..." }
```

## lookup

$lookup: (query, options?) \to result$

Validates `query.identity` with `requireIdentity`, prunes any expired entries (`expires < Date.now() + 1000` or invalid/non-finite `expires`) from storage for `{ identity, domain }` even when no valid candidate remains, and selects the matching unexpired grant with the fewest `numResolvers`.

- `query`: `{ identity, domain, resource, method, bindings? }`. HTTP `method` is matched case-insensitively. When `query.bindings` is provided, static `grant.bindings` entries are matched via deep value equality (`Val.equal`), while `${...}` template strings on resolver-backed grants (`numResolvers > 0`) are tolerated.
- `options`: `{ includeBound = true, storage? }`. Pass `includeBound: false` to skip zero-resolver bound grants (`numResolvers == 0`).
- Returns `{ credential: { rune, nonce }, resources }` where each entry in `resources` has `{ domain, method, name, bindings }`, or `undefined` if no unexpired grant matches.

```coffeescript
import { lookup } from "@dashkite/runes-client"

result = lookup
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "get"

if result?
  console.log result.credential.rune
```

## has

$has: (query, options?) \to boolean$

Validates `query.identity` and delegates to `lookup(query, options)`, returning `true` when an unexpired matching grant exists and `false` otherwise.

```coffeescript
import { has } from "@dashkite/runes-client"

canAccess = has
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "get"
```

## hasGrant

$hasGrant: (rune, query) \to boolean$

Evaluates an isolated Base64 `rune` string without accessing storage. Validates both `query.identity` and the decoded rune `identity` with `requireIdentity`, throwing `UnboundIdentityError` if either is invalid or if they differ. Checks expiration (`checkExpiration`), `domain` equality, `resources` (`include`, `exclude`, or array), case-insensitive `method`, and static `bindings` when `query.bindings` is provided.

```coffeescript
import { hasGrant } from "@dashkite/runes-client"

isValid = hasGrant myRuneToken,
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  resource: "workspace"
  method: "get"
```

## remove

$remove: (details, options?) \to \emptyset$

Validates `details.identity` with `requireIdentity` and removes all stored grant entries matching `{ rune, nonce }` under `{ identity, domain }`. Returns `null`.

```coffeescript
import { remove } from "@dashkite/runes-client"

remove
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
  rune: "..."
  nonce: "..."
```

## removeBound

$removeBound: (details, options?) \to \emptyset$

Validates `details.identity` with `requireIdentity` and deletes all stored grants with `numResolvers == 0` under `{ identity, domain }` while retaining resolver-backed grants. Returns `null`.

```coffeescript
import { removeBound } from "@dashkite/runes-client"

removeBound
  identity: "alice@acme.org"
  domain: "api.dashkite.io"
```

## clear

$clear: (details, options?) \to \emptyset$

Validates `details.identity` with `requireIdentity` and atomically clears stored credentials for `identity`. When `details.domain` is provided, only that domain's grants are removed; when `details.domain` is omitted, the entire `"runes:<identity>"` entry is removed from `@dashkite/storage`. Returns `null`.

```coffeescript
import { clear } from "@dashkite/runes-client"

clear { identity: "alice@acme.org" }
```
