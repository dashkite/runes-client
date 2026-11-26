# Runes Client Testing Approach

This document outlines the testing strategy for the `@dashkite/runes-client` module.

## General Approach

The testing methodology relies on `@dashkite/amen` and `@dashkite/assert` with zero mocks.

- `test/index.coffee` uses `createMemoryStorage()` from `@dashkite/storage/memory` and `openFileStorage` from `@dashkite/storage/file` (against real `fs.mkdtemp` temporary directories cleaned up in `finally`, with zero synchronous `fs.*Sync` calls).
- A local JSON64 rune builder (`JSON64.encode`) constructs test tokens directly from `test/authorization.yaml` and programmatic grant fixtures without server-side dependencies.
- Tests cover `store`, `lookup`, `has`, `(rune, nonce)` deduplication, `include`/`exclude`/array `resources`, case-insensitive HTTP methods, static `bindings` matching (including omitted/`undefined` `query.bindings` matching vs. enforced `{}`/non-object `query.bindings`) and `${...}` resolver template tolerance, expiration pruning (mixed, partial per-method across and within bundles, all-expired, and `NaN`), `hasGrant`, `remove`, `removeBound`, `clear`, the full fail-closed `UnboundIdentityError` matrix, and file-backed persistence round-trips across `flush()` and reopen.

## Running Tests and Linting

From the repository root:

```bash
npx genie lint
pnpm test
```
