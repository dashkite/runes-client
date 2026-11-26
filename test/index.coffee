import fs from "node:fs/promises"
import os from "node:os"
import Path from "node:path"
import assert from "@dashkite/assert"
import { test, success } from "@dashkite/amen"
import print from "@dashkite/amen-console"
import { createMemoryStorage } from "@dashkite/storage/memory"
import { openFileStorage } from "@dashkite/storage/file"
import { confidential } from "panda-confidential"

import { JSON64 } from "../src/helpers"
import {
  UnboundIdentityError
  isValidIdentity
  requireIdentity
  createClient
  store
  lookup
  has
  hasGrant
  remove
  removeBound
  clear
} from "../src"

import authorization from "./authorization"

Confidential = confidential()

resolveExpires = ( expires ) ->
  if typeof expires == "string"
    expires
  else if expires?.days?
    target = Date.now() + expires.days * 86400000
    ( new Date target ).toISOString()
  else if expires?.seconds?
    target = Date.now() + expires.seconds * 1000
    ( new Date target ).toISOString()
  else
    expires

buildRune = ( spec, overrides = {}) ->
  payload = Object.assign {}, spec, overrides
  if payload.expires?
    payload.expires = resolveExpires payload.expires
  nonce = await JSON64.nonce()
  sigBytes = await Confidential.randomBytes 16
  sig = Confidential.convert { from: "bytes", to: "base64" }, sigBytes
  rune = JSON64.encode [ payload, sig ]
  { rune, nonce }

assertUnboundError = ( fn ) ->
  threw = false
  try
    fn()
  catch error
    threw = error instanceof UnboundIdentityError
    if !threw
      throw error
  assert.equal true, threw

withTempDir = ( fn ) ->
  tmpRoot = await fs.mkdtemp ( Path.join os.tmpdir(), "runes-client-test-" )
  try
    await fn tmpRoot
  finally
    await fs.rm tmpRoot, { recursive: true, force: true }

futureIso = ( ms = 60000 ) ->
  target = Date.now() + ms
  ( new Date target ).toISOString()

pastIso = ( ms = 60000 ) ->
  target = Date.now() - ms
  ( new Date target ).toISOString()

makeSimpleAuth = ( overrides = {}) ->
  Object.assign
    domain: "api.dashkite.io"
    identity: "alice@acme.org"
    expires: futureIso()
    grants: []
    overrides

do ->

  baseCred = await buildRune authorization

  print await test "@dashkite/runes-client", [

    test "identity validation helpers", ->
      assert.equal true, ( isValidIdentity "alice@acme.org" )
      assert.equal true, ( isValidIdentity "  alice@acme.org  " )
      assert.equal "alice@acme.org", ( requireIdentity "  alice@acme.org  " )
      for bad in [ undefined, null, "", "   ", "anonymous", "Anonymous",
        "  ANONYMOUS  ", 42, {}]
        assert.equal false, ( isValidIdentity bad )
        assertUnboundError -> requireIdentity bad
      return

    test "store, lookup, has, and deduplication", ->
      mem = createMemoryStorage()
      client = createClient mem

      assert.equal null, ( client.store baseCred )
      assert.equal true, ( mem.has "runes:alice@acme.org" )

      # Deduplicating identical (rune, nonce) does not multiply bundles
      storedDomain = ( mem.get "runes:alice@acme.org" )[ "foo.dashkite.io" ]
      beforeCount = storedDomain.length
      client.store baseCred
      afterDomain = ( mem.get "runes:alice@acme.org" )[ "foo.dashkite.io" ]
      assert.equal beforeCount, afterDomain.length

      boundResult = client.lookup
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "account"
        method: "get"
      assert boundResult?
      assert.deepEqual baseCred, boundResult.credential
      assert.deepEqual [], boundResult.resources

      wsResult = client.lookup
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "GET"
      assert wsResult?
      assert.deepEqual baseCred, wsResult.credential
      assert.deepEqual [
        domain: undefined
        method: undefined
        name: "workspaces"
        bindings:
          account: "${ account.address }"
      ], wsResult.resources

      hasAliceWs = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
      assert.equal true, hasAliceWs

      hasBobWs = client.has
        identity: "bob@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
      assert.equal false, hasBobWs

    test "resolver count preference, includeBound, and resolver metadata", ->
      mem = createMemoryStorage()
      client = createClient mem

      twoResAuth = makeSimpleAuth
        resolvers:
          r1:
            action:
              name: "request"
              value:
                domain: "api.dashkite.io"
                method: "GET"
                resource:
                  name: "org"
                  bindings: { org: "acme" }
          r2:
            action:
              name: "request"
              value:
                domain: "api.dashkite.io"
                method: "GET"
                resource:
                  name: "member"
        grants: [
          resources: [ "post" ]
          methods: [ "PUT" ]
          resolvers: [ "r1", "r2" ]
        ]
      twoResCred = await buildRune twoResAuth

      oneResAuth = makeSimpleAuth
        resolvers:
          r1:
            action:
              name: "request"
              value:
                domain: "api.dashkite.io"
                method: "GET"
                resource:
                  name: "org"
                  bindings: { org: "acme" }
        grants: [
          resources: [ "post" ]
          methods: [ "put" ]
          resolvers: [ "r1" ]
        ]
      oneResCred = await buildRune oneResAuth

      boundAuth = makeSimpleAuth
        grants: [
          resources: [ "post" ]
          methods: [ "put" ]
        ]
      boundCred = await buildRune boundAuth

      client.store twoResCred
      client.store oneResCred
      client.store boundCred

      query =
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "put"

      bestBound = client.lookup query
      assert.deepEqual boundCred, bestBound.credential

      bestResolver = client.lookup query, { includeBound: false }
      assert.deepEqual oneResCred, bestResolver.credential
      assert.deepEqual [
        domain: "api.dashkite.io"
        method: "get"
        name: "org"
        bindings: { org: "acme" }
      ], bestResolver.resources

    test "include, exclude, array resources, and method case", ->
      mem = createMemoryStorage()
      client = createClient mem

      credAuth = makeSimpleAuth
        grants: [
          {
            resources: { include: [ "post", "comment" ]}
            methods: [ "GET", "Post" ]
          }
          {
            resources: { exclude: [ "secret", "post", "comment" ]}
            methods: [ "DELETE" ]
          }
        ]
      cred = await buildRune credAuth
      client.store cred

      canGetPost = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "get"
      assert.equal true, canGetPost

      canPostComment = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "comment"
        method: "POST"
      assert.equal true, canPostComment

      canGetAuthor = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "author"
        method: "get"
      assert.equal false, canGetAuthor

      canDeleteAuthor = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "author"
        method: "delete"
      assert.equal true, canDeleteAuthor

      canDeleteSecret = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "secret"
        method: "delete"
      assert.equal false, canDeleteSecret

    test "static bindings matching and template tolerance", ->
      mem = createMemoryStorage()
      client = createClient mem

      staticAuth = makeSimpleAuth
        grants: [
          resources: [ "account" ]
          methods: [ "get" ]
          bindings:
            email: "alice@acme.org"
            role: "editor"
        ]
      staticCred = await buildRune staticAuth
      client.store staticCred

      # Matching static bindings
      matchedStatic = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: { email: "alice@acme.org", role: "editor" }
      assert.equal true, matchedStatic

      # Mismatched static binding
      mismatchedStatic = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: { email: "bob@acme.org", role: "editor" }
      assert.equal false, mismatchedStatic

      # Missing binding key
      missingKey = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: { email: "alice@acme.org" }
      assert.equal false, missingKey

      # Template tolerance on resolver-backed grant
      client.store baseCred
      toleratedTemplate = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
        bindings: { workspace: "acme" }
      assert.equal true, toleratedTemplate

      # Template NOT tolerated when grant has zero resolvers
      unboundTemplateAuth = makeSimpleAuth
        domain: "tmpl.dashkite.io"
        grants: [
          resources: [ "workspace" ]
          methods: [ "get" ]
          bindings: { workspace: "${ workspaces[*].address }" }
        ]
      unboundTemplateCred = await buildRune unboundTemplateAuth
      client.store unboundTemplateCred
      rejectedTemplate = client.has
        identity: "alice@acme.org"
        domain: "tmpl.dashkite.io"
        resource: "workspace"
        method: "get"
        bindings: { workspace: "acme" }
      assert.equal false, rejectedTemplate

    test "expiration pruning for mixed, all-expired, and NaN expires", ->
      mem = createMemoryStorage()
      client = createClient mem

      expiredAuth = makeSimpleAuth
        expires: pastIso()
        grants: [{ resources: [ "post" ], methods: [ "get" ]}]
      expiredCred = await buildRune expiredAuth

      nanAuth = makeSimpleAuth
        expires: "not-a-valid-date"
        grants: [{ resources: [ "post" ], methods: [ "get" ]}]
      nanCred = await buildRune nanAuth

      validAuth = makeSimpleAuth
        expires: futureIso()
        grants: [{ resources: [ "post" ], methods: [ "get" ]}]
      validCred = await buildRune validAuth

      client.store expiredCred
      client.store nanCred
      client.store validCred

      match = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "get"
      assert.deepEqual validCred, match.credential
      stored = ( mem.get "runes:alice@acme.org" )[ "api.dashkite.io" ]
      assert.equal 1, stored.length

      # All-expired still prunes storage and returns undefined
      memOnlyExpired = createMemoryStorage()
      expiredClient = createClient memOnlyExpired
      expiredClient.store expiredCred
      assert.equal true, ( memOnlyExpired.has "runes:alice@acme.org" )
      none = expiredClient.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "get"
      assert.equal undefined, none
      assert.equal false, ( memOnlyExpired.has "runes:alice@acme.org" )

    test "partial per-method expiration pruning across and within bundles", ->
      mem = createMemoryStorage()
      client = createClient mem

      expiredGetAuth = makeSimpleAuth
        expires: pastIso()
        grants: [{ resources: [ "post" ], methods: [ "GET" ]}]
      expiredGetCred = await buildRune expiredGetAuth

      validPostAuth = makeSimpleAuth
        expires: futureIso()
        grants: [{ resources: [ "post" ], methods: [ "POST" ]}]
      validPostCred = await buildRune validPostAuth

      client.store expiredGetCred
      client.store validPostCred

      # Querying unexpired POST prunes expired GET bundle, keeps POST bundle
      postMatch = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "post"
      assert postMatch?
      assert.deepEqual validPostCred, postMatch.credential

      storedAfterPost = ( mem.get "runes:alice@acme.org" )[ "api.dashkite.io" ]
      assert.equal 1, storedAfterPost.length
      assert.equal false, ( "get" of storedAfterPost[ 0 ].methods )
      assert.equal true, ( "post" of storedAfterPost[ 0 ].methods )

      # Querying expired GET returns undefined while POST remains intact
      getMatch = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "get"
      assert.equal undefined, getMatch
      postStillPresent = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "post"
      assert.equal true, postStillPresent

      # Single bundle with mixed per-method expirations prunes only expired key
      singleMem = createMemoryStorage()
      singleClient = createClient singleMem
      mixedBundleAuth = makeSimpleAuth
        expires: futureIso()
        grants: [{ resources: [ "post" ], methods: [ "GET", "POST" ]}]
      mixedCred = await buildRune mixedBundleAuth
      singleClient.store mixedCred
      identityData = singleMem.get "runes:alice@acme.org"
      identityData[ "api.dashkite.io" ][ 0 ].methods.get.expires = pastIso()
      singleMem.set "runes:alice@acme.org", identityData

      mixedPost = singleClient.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "post"
      assert mixedPost?
      assert.deepEqual mixedCred, mixedPost.credential

      pruned = ( singleMem.get "runes:alice@acme.org" )[ "api.dashkite.io" ]
      assert.equal 1, pruned.length
      assert.equal false, ( "get" of pruned[ 0 ].methods )
      assert.equal true, ( "post" of pruned[ 0 ].methods )

      mixedGet = singleClient.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "get"
      assert.equal undefined, mixedGet

    test "hasGrant validates identity, domain, grant, expiration, bindings", ->
      grantAuth = makeSimpleAuth
        grants: [
          resources: [ "post" ]
          methods: [ "PUT" ]
          bindings: { author: "alice" }
        ]
      cred = await buildRune grantAuth

      expiredGrantAuth = makeSimpleAuth
        expires: pastIso()
        grants: [{ resources: [ "post" ], methods: [ "put" ]}]
      expiredCred = await buildRune expiredGrantAuth

      gValid = hasGrant cred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "put"
        bindings: { author: "alice" }
      assert.equal true, gValid

      gOtherDomain = hasGrant cred.rune,
        identity: "alice@acme.org"
        domain: "other.dashkite.io"
        resource: "post"
        method: "put"
      assert.equal false, gOtherDomain

      gOtherResource = hasGrant cred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "comment"
        method: "put"
      assert.equal false, gOtherResource

      gOtherMethod = hasGrant cred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "delete"
      assert.equal false, gOtherMethod

      gOtherBinding = hasGrant cred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "put"
        bindings: { author: "bob" }
      assert.equal false, gOtherBinding

      gExpired = hasGrant expiredCred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "post"
        method: "put"
      assert.equal false, gExpired

    test "omitted query.bindings against static grant.bindings", ->
      mem = createMemoryStorage()
      client = createClient mem

      staticAuth = makeSimpleAuth
        grants: [
          resources: [ "account" ]
          methods: [ "get" ]
          bindings:
            email: "alice@acme.org"
            role: "editor"
        ]
      staticCred = await buildRune staticAuth
      client.store staticCred

      # Omitted query.bindings matches static grant.bindings
      omittedLookup = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
      assert omittedLookup?
      assert.deepEqual staticCred, omittedLookup.credential

      omittedHas = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
      assert.equal true, omittedHas

      omittedHasGrant = hasGrant staticCred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
      assert.equal true, omittedHasGrant

      # Explicit bindings: undefined matches like omitted bindings
      explicitUndefinedLookup = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: undefined
      assert explicitUndefinedLookup?
      assert.deepEqual staticCred, explicitUndefinedLookup.credential

      explicitUndefinedHas = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: undefined
      assert.equal true, explicitUndefinedHas

      explicitUndefinedHasGrant = hasGrant staticCred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: undefined
      assert.equal true, explicitUndefinedHasGrant

      # Providing empty or non-object bindings enforces static grant.bindings
      emptyBindingsLookup = client.lookup
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: {}
      assert.equal undefined, emptyBindingsLookup

      emptyBindingsHas = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: {}
      assert.equal false, emptyBindingsHas

      emptyBindingsHasGrant = hasGrant staticCred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: {}
      assert.equal false, emptyBindingsHasGrant

      badBindingsHas = client.has
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: "not-an-object"
      assert.equal false, badBindingsHas

      badBindingsHasGrant = hasGrant staticCred.rune,
        identity: "alice@acme.org"
        domain: "api.dashkite.io"
        resource: "account"
        method: "get"
        bindings: "not-an-object"
      assert.equal false, badBindingsHasGrant

    test "remove, removeBound, and clear", ->
      mem = createMemoryStorage()
      client = createClient mem

      client.store baseCred
      otherDomainAuth = makeSimpleAuth
        domain: "other.dashkite.io"
        grants: [{ resources: [ "note" ], methods: [ "get" ]}]
      otherDomainCred = await buildRune otherDomainAuth
      client.store otherDomainCred

      # removeBound removes zero-resolver grant and retains resolver grants
      client.removeBound
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
      hasAccountAfterBound = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "account"
        method: "get"
      assert.equal false, hasAccountAfterBound

      hasWsAfterBound = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
      assert.equal true, hasWsAfterBound

      # remove removes specific (rune, nonce)
      client.remove
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        rune: baseCred.rune
        nonce: baseCred.nonce
      hasWsAfterRemove = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
      assert.equal false, hasWsAfterRemove

      hasNoteAfterRemove = client.has
        identity: "alice@acme.org"
        domain: "other.dashkite.io"
        resource: "note"
        method: "get"
      assert.equal true, hasNoteAfterRemove

      # clear with domain removes only that domain
      client.store baseCred
      client.clear { identity: "alice@acme.org", domain: "foo.dashkite.io" }
      hasWsAfterClearDomain = client.has
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "workspace"
        method: "get"
      assert.equal false, hasWsAfterClearDomain

      hasNoteAfterClearDomain = client.has
        identity: "alice@acme.org"
        domain: "other.dashkite.io"
        resource: "note"
        method: "get"
      assert.equal true, hasNoteAfterClearDomain

      # clear without domain removes entire identity entry
      client.clear { identity: "alice@acme.org" }
      assert.equal false, ( mem.has "runes:alice@acme.org" )

    test "fail-closed identity matrix across all operations", ->
      mem = createMemoryStorage()
      client = createClient mem
      badIdentities = [
        undefined
        null
        ""
        "   "
        "anonymous"
        "Anonymous"
        "  ANONYMOUS  "
        123
      ]

      for bad in badIdentities
        badCred = await buildRune ( makeSimpleAuth { identity: bad })
        assertUnboundError -> client.store badCred
        assertUnboundError -> client.store baseCred, { identity: bad }
        assertUnboundError -> client.store { baseCred..., identity: bad }
        assertUnboundError -> client.lookup
          identity: bad
          domain: "foo.dashkite.io"
          resource: "account"
          method: "get"
        assertUnboundError -> client.has
          identity: bad
          domain: "foo.dashkite.io"
          resource: "account"
          method: "get"
        assertUnboundError -> client.hasGrant baseCred.rune,
          identity: bad
          domain: "foo.dashkite.io"
          resource: "account"
          method: "get"
        assertUnboundError -> client.remove
          identity: bad
          domain: "foo.dashkite.io"
          rune: baseCred.rune
          nonce: baseCred.nonce
        assertUnboundError -> client.removeBound
          identity: bad
          domain: "foo.dashkite.io"
        assertUnboundError -> client.clear { identity: bad }

      # Mismatched explicit identity and query identity
      assertUnboundError -> client.store baseCred, { identity: "bob@acme.org" }
      assertUnboundError ->
        client.store { baseCred..., identity: "bob@acme.org" }
      assertUnboundError -> client.hasGrant baseCred.rune,
        identity: "bob@acme.org"
        domain: "foo.dashkite.io"
        resource: "account"
        method: "get"

      # Empty nonce / empty domain validation
      assert.throws -> client.store { rune: baseCred.rune, nonce: "" }
      badDomain = await buildRune ( makeSimpleAuth { domain: "" })
      assert.throws -> client.store badDomain

    test "top-level API with options.storage override", ->
      mem = createMemoryStorage()
      assert.equal null, ( store baseCred, { storage: mem })
      hasAccount = has {
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "account"
        method: "get"
      }, { storage: mem }
      assert.equal true, hasAccount
      match = lookup {
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        resource: "account"
        method: "get"
      }, { storage: mem }
      assert.deepEqual baseCred, match.credential
      removeBound { identity: "alice@acme.org", domain: "foo.dashkite.io" },
        { storage: mem }
      remove {
        identity: "alice@acme.org"
        domain: "foo.dashkite.io"
        rune: baseCred.rune
        nonce: baseCred.nonce
      }, { storage: mem }
      clear { identity: "alice@acme.org" }, { storage: mem }
      assert.equal false, ( mem.has "runes:alice@acme.org" )

    test "file-backed persistence via @dashkite/storage/file", ->
      await withTempDir ( tmpRoot ) ->
        filePath = Path.join tmpRoot, ".kite", "credentials.json"
        fileStore = await openFileStorage { path: filePath }
        fileClient = createClient fileStore
        fileClient.store baseCred
        await fileStore.flush()

        reopened = await openFileStorage { path: filePath }
        reopenedClient = createClient reopened
        found = reopenedClient.lookup
          identity: "alice@acme.org"
          domain: "foo.dashkite.io"
          resource: "workspace"
          method: "get"
        assert found?
        assert.deepEqual baseCred, found.credential

        reopenedClient.clear { identity: "alice@acme.org" }
        await reopened.flush()

        afterClear = await openFileStorage { path: filePath }
        afterClient = createClient afterClear
        foundAfter = afterClient.lookup
          identity: "alice@acme.org"
          domain: "foo.dashkite.io"
          resource: "workspace"
          method: "get"
        assert.equal undefined, foundAfter

  ]

  process.exit if success then 0 else 1
