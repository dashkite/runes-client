# Runes Client Interfaces

This document defines the architectural boundaries for `@dashkite/runes-client`.
For complete signatures and parameter descriptions, read [Reference](reference.md).

## Public Interface

The public interface exposes capability storage, bound identity enforcement, and client-side grant matching through `@dashkite/runes-client`.
Callers at this boundary are untrusted.
Every public entry point MUST validate preconditions, enforce the non-empty bound `identity` invariant, and fail fast on contract violations by throwing `UnboundIdentityError`, `TypeError`, or `Error`.

When callers supply a custom `@dashkite/storage` adapter via `createClient` or per-call `options.storage`, the adapter implements the external `{ get, set, remove }` storage protocol (or wraps it under `{ storage }`).
Values returned by external storage `get` calls are untrusted outputs and MUST be validated at the caller boundary before indexing, matching, or pruning grant bundles.

- **Root Package Entrypoint (`@dashkite/runes-client`, `src/index.coffee`)**:
  - [`UnboundIdentityError`](reference.md#unboundidentityerror): Error subclass thrown when an operation receives a missing, empty, whitespace-only, non-string, `"anonymous"`, or mismatched `identity`.
  - [`isValidIdentity`](reference.md#isvalididentity): Predicate returning `true` when `identity` trims to a non-empty string other than `"anonymous"` (case-insensitive) and `false` otherwise.
  - [`requireIdentity`](reference.md#requireidentity): Validates `identity` and returns the trimmed bound identity string, throwing `UnboundIdentityError` on invalid input.
  - [`createClient`](reference.md#createclient): Factory binding `{ store, lookup, has, hasGrant, remove, removeBound, clear }` to a `@dashkite/storage` adapter.
  - [`store`](reference.md#store): Decodes a Base64 `credential.rune`, verifies bound `identity`, `nonce`, and `domain` invariants, deduplicates `{ rune, nonce }` pairs, and persists grant bundles under `"runes:<identity>"`.
  - [`lookup`](reference.md#lookup): Validates `query.identity`, prunes expired grant tuples for `{ identity, domain }` from storage, and selects the matching unexpired capability requiring the fewest dynamic resolvers (`numResolvers`).
  - [`has`](reference.md#has): Validates `query.identity` and returns `true` when `lookup` finds an unexpired matching capability.
  - [`hasGrant`](reference.md#hasgrant): Evaluates an isolated Base64 `rune` string against `{ identity, domain, resource, method, bindings }` in memory without accessing storage.
  - [`remove`](reference.md#remove): Validates `details.identity` and deletes stored grant bundles matching `{ rune, nonce }` under `{ identity, domain }`.
  - [`removeBound`](reference.md#removebound): Validates `details.identity` and deletes zero-resolver bound grant bundles (`numResolvers` equal to `0`) under `{ identity, domain }` while preserving resolver-backed grants.
  - [`clear`](reference.md#clear): Validates `details.identity` and clears stored grants for `details.domain` or deletes the entire `"runes:<identity>"` record when `domain` is omitted.

## Internal Interfaces

Internal interfaces connect internal modules within `src/`.
Callers at these boundaries are trusted.
Internal module exports assume boundary contracts are satisfied and MUST NOT duplicate defensive runtime guards.

- **Identity Key Formatting (`src/identity.coffee`)**:
  - `storageKey`: Formats the canonical `"runes:<identity>"` key consumed by `src/index.coffee`, alongside exporting `UnboundIdentityError`, `isValidIdentity`, and `requireIdentity`.
- **Base64 JSON Codec (`src/helpers.coffee`)**:
  - `JSON64`: Internal serialization object exposing `nonce`, `encode`, and `decode` over `panda-confidential` for Base64-encoded JSON capability payloads.

## Boundary Evolution

Boundaries remain fluid during iterative development.
Authors MAY promote or demote symbols across public and internal boundaries provided they update the Contract Triad in lockstep:
1. Update Code: Add strict precondition validation when promoting a symbol to the public interface, or remove redundant defensive guards when demoting a symbol to an internal interface.
2. Update Tests: Add or update boundary precondition rejection tests and postcondition assertions in the corresponding test module.
3. Update Documentation: Update both `docs/interfaces.md` and `docs/reference.md`.
