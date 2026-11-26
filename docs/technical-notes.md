# Technical Notes

### Capability-based Security Model

The runes architecture relies on a capability-based security model. A capability-based security model embeds access rights directly into a token, eliminating client-side centralized permission lookups. The [W3C Web Authentication Working Group](https://www.w3.org/TR/webauthn-2/) and general computer science principles ([Wikipedia: Capability-based security](https://en.wikipedia.org/wiki/Capability-based_security)) outline how this model distributes trust. The token contains the authorization payload alongside a cryptographic Message Authentication Code (MAC) signature verified server-side.

### Client Boundary & Fail-Closed Identity Invariant

`@dashkite/runes-client` is a lightweight client module backed by `@dashkite/storage`, `@dashkite/joy`, and `panda-confidential`. It contains zero `node:*` imports and zero server-side policy evaluation dependencies. Cryptographic MAC verification and full policy evaluation execute strictly on server intermediaries.

Every operation (`store`, `lookup`, `has`, `hasGrant`, `remove`, `removeBound`, `clear`) enforces a fail-closed `identity` invariant via `requireIdentity`. Passing `undefined`, `null`, non-string values, empty or whitespace-only strings, `"anonymous"` (case-insensitive), or a mismatched explicit/query `identity` throws `UnboundIdentityError` immediately.

### Capability Matching & Pruning Strategy

1. **Per-Grant Resolver Count**: Each indexed grant records `numResolvers = grant.resolvers?.length ? 0` alongside normalized lowercase HTTP methods and `grant.bindings`.
2. **Best Match**: `lookup` selects the unexpired candidate grant with the fewest `numResolvers` (`0` when `includeBound` is `true`, or the smallest positive `numResolvers` when `includeBound` is `false`).
3. **Static Bindings**: When `query.bindings` is supplied, static `grant.bindings` values are compared using `@dashkite/joy/value` (`Val.equal`). Dynamic `${...}` template strings are ignored only on resolver-backed grants (`numResolvers > 0`).
4. **Expiration Pruning**: `checkExpiration` rejects non-finite (`NaN`) or past timestamps (within a 1-second safety margin). During `lookup`, expired entries are pruned from `@dashkite/storage` even when zero valid candidates remain.

### Storage Schema

Credentials are persisted through `@dashkite/storage` under keys of the form `"runes:<identity>"`, storing a JSON map keyed by `domain`. Repeated `store` calls for the same `{ rune, nonce }` deduplicate existing entries for that pair, and `clear` removes either a single domain or the entire identity key atomically.

### Base64 Serialization

Rune tokens are serialized as Base64-encoded JSON (`JSON64`). The client uses `panda-confidential` to convert between UTF-8 strings and Base64 safely in both Node.js and browser environments.
