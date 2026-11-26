import Storage from "@dashkite/storage"
import * as Val from "@dashkite/joy/value"
import { JSON64 } from "./helpers"
import {
  UnboundIdentityError
  isValidIdentity
  requireIdentity
  storageKey
} from "./identity"

isStorage = ( candidate ) ->
  ( candidate? ) &&
    ( typeof candidate.get == "function" ) &&
    ( typeof candidate.set == "function" ) &&
    ( typeof candidate.remove == "function" )

resolveStorage = ( candidate, fallback = Storage ) ->
  chosen = candidate ? fallback
  if isStorage chosen
    chosen
  else if isStorage chosen?.storage
    chosen.storage
  else
    throw new TypeError "Expected a @dashkite/storage adapter"

normalizeMethod = ( method ) ->
  if typeof method == "string"
    trimmed = method.trim().toLowerCase()
    if trimmed.length > 0 then trimmed else undefined
  else
    undefined

requireNonEmptyString = ( value, label ) ->
  if ( typeof value != "string" ) || ( value.trim().length == 0 )
    throw new Error "#{ label } must be a non-empty string"
  value.trim()

checkExpiration = ( expires ) ->
  if expires?
    timestamp = ( new Date expires ).getTime()
    ( Number.isFinite timestamp ) && ( timestamp >= Date.now() + 1000 )
  else
    false

isTemplateValue = ( value ) ->
  ( typeof value == "string" ) && /\$\{[^}]+\}/.test value

bindingEntryMatches = ( queryBindings, hasResolvers ) ->
  ([ key, expected ]) ->
    if hasResolvers && ( isTemplateValue expected )
      true
    else
      ( key of queryBindings ) && ( Val.equal queryBindings[ key ], expected )

bindingsMatch = ( grantBindings, queryBindings, hasResolvers = false ) ->
  if ( !queryBindings? ) || ( !grantBindings? )
    true
  else if typeof queryBindings != "object"
    false
  else
    entries = Object.entries grantBindings
    matcher = bindingEntryMatches queryBindings, hasResolvers
    entries.every matcher

resourcesFind = ( resolver, resources ) ->
  if resolver?.action?
    if resolver.action.name == "request"
      { domain, method, resource } = resolver.action.value ? {}
      if resource?.name?
        resources.push
          domain: domain
          method: normalizeMethod method
          name: resource.name
          bindings: resource.bindings
    else
      next = resolver.action.value ? resolver.action.action
      if next?
        resourcesFind next, resources
  undefined

getResolverResources = ( resolver ) ->
  resources = []
  resourcesFind resolver, resources
  resources

collectResolverResources = ( resolvers ) ->
  resources = []
  if resolvers?
    for key, resolver of resolvers
      resources.push ( getResolverResources resolver )...
  resources

grantMatchesResource = ( grant, resource ) ->
  if typeof resource != "string"
    false
  else if grant.exclude?
    !( resource in grant.exclude )
  else if grant.include?
    resource in grant.include
  else if Array.isArray grant.resources
    resource in grant.resources
  else if grant.resources?.exclude?
    !( resource in grant.resources.exclude )
  else if grant.resources?.include?
    resource in grant.resources.include
  else
    false

grantHasMethod = ( methods, normalizedMethod ) ->
  if Array.isArray methods
    methods.some ( method ) ->
      ( normalizeMethod method ) == normalizedMethod
  else
    false

pruneBundle = ( bundle ) ->
  methods = bundle?.methods ? {}
  validMethods = {}
  changed = false
  keptCount = 0
  for method, tuple of methods
    if checkExpiration tuple?.expires
      validMethods[ method ] = tuple
      keptCount += 1
    else
      changed = true
  {
    changed
    bundle: if keptCount > 0 then { bundle..., methods: validMethods } else null
  }

pruneExpiredBundles = ( bundles ) ->
  validBundles = []
  changed = false
  for bundle in bundles
    result = pruneBundle bundle
    if result.changed
      changed = true
    if result.bundle?
      validBundles.push result.bundle
  { validBundles, changed }

grantMatchesRune = ({ rune, nonce }) ->
  ( grant ) ->
    ( Object.values grant.methods ).some ( value ) ->
      ( value.rune == rune ) && ( value.nonce == nonce )

removeRune = ( credential, grants ) ->
  matches = grantMatchesRune credential
  grants.filter ( grant ) -> !( matches grant )

grantHasBoundMethod = ( grant ) ->
  ( Object.values grant.methods ).some ( value ) ->
    ( value.numResolvers ? 0 ) == 0

removeBoundRunes = ( grants ) ->
  grants.filter ( grant ) -> !( grantHasBoundMethod grant )

persistIdentity = ( activeStorage, key, identityData ) ->
  if ( Object.keys identityData ).length > 0
    activeStorage.set key, identityData
  else
    activeStorage.remove key
  null

getCandidateRunes = ({ resource, method, bindings }, grants ) ->
  candidates = []
  for grant in grants
    tuple = grant.methods?[ method ]
    if ( tuple? ) && ( grantMatchesResource grant, resource )
      hasResolvers = ( tuple.numResolvers ? 0 ) > 0
      if bindingsMatch grant.bindings, bindings, hasResolvers
        candidates.push tuple
  candidates

bestMatch = ( candidates, includeBound = true ) ->
  best = null
  for tuple in candidates
    numResolvers = tuple.numResolvers ? 0
    if includeBound || ( numResolvers != 0 )
      if ( !best? ) || ( numResolvers < ( best.numResolvers ? 0 ))
        best = tuple
  best

extractGrantResolvers = ( grant, resolvers ) ->
  if ( Array.isArray grant.resolvers ) && ( grant.resolvers.length > 0 )
    grantResolvers = {}
    for resolverName in grant.resolvers
      if resolvers?[ resolverName ]?
        grantResolvers[ resolverName ] = resolvers[ resolverName ]
    grantResolvers
  else
    undefined

buildBundle = ({ grant, resolvers, credential, expires }) ->
  bundle =
    methods: {}
  if grant.resources?.exclude?
    bundle.exclude = grant.resources.exclude
  else if grant.resources?
    bundle.include = grant.resources.include ? grant.resources
  if grant.bindings?
    bundle.bindings = grant.bindings
  numResolvers = if Array.isArray grant.resolvers
    grant.resolvers.length
  else
    0
  grantResolvers = extractGrantResolvers grant, resolvers
  for method in ( grant.methods ? [])
    normalized = normalizeMethod method
    if normalized?
      bundle.methods[ normalized ] =
        rune: credential.rune
        nonce: credential.nonce
        expires: expires
        numResolvers: numResolvers
        grantResolvers: grantResolvers
  bundle

validateExplicitIdentity = ( container, expected, label ) ->
  if ( container? ) && ( "identity" of container )
    explicit = requireIdentity container.identity,
      "#{ label } identity must be a non-empty bound string"
    if explicit != expected
      throw new UnboundIdentityError "#{ label } identity does not match rune"
  undefined

decodeAuthorization = ( rune ) ->
  requireNonEmptyString rune, "Credential rune"
  decoded = JSON64.decode rune
  authorization = decoded?[ 0 ]
  if !(( authorization? ) && ( typeof authorization == "object" ))
    throw new Error "Invalid rune authorization payload"
  authorization

createClient = ( defaultStorage = Storage ) ->
  baseStorage = resolveStorage defaultStorage

  store = ( credential, options = {}) ->
    if !(( credential? ) && ( typeof credential == "object" ))
      throw new Error "Credential object is required"
    rune = requireNonEmptyString credential.rune, "Credential rune"
    nonce = requireNonEmptyString credential.nonce, "Credential nonce"
    authorization = decodeAuthorization rune
    identity = requireIdentity authorization.identity,
      "Credential rune must bind a non-empty identity"
    validateExplicitIdentity credential, identity, "Credential"
    validateExplicitIdentity options, identity, "Option"
    domain = requireNonEmptyString authorization.domain, "Authorization domain"
    activeStorage = resolveStorage options?.storage, baseStorage
    key = storageKey identity
    _identity = ( activeStorage.get key ) ? {}
    existing = _identity[ domain ] ? []
    deduped = removeRune { rune, nonce }, existing
    for grant in ( authorization.grants ? [])
      bundle = buildBundle
        grant: grant
        resolvers: authorization.resolvers
        credential: { rune, nonce }
        expires: authorization.expires
      deduped.push bundle
    _identity[ domain ] = deduped
    activeStorage.set key, _identity
    null

  lookup = ( query = {}, options = {}) ->
    identity = requireIdentity query?.identity
    domain = query?.domain
    resource = query?.resource
    normalizedMethod = normalizeMethod query?.method
    includeBound = options?.includeBound ? true
    activeStorage = resolveStorage options?.storage, baseStorage
    validDomain = ( typeof domain == "string" ) && ( domain.trim().length > 0 )
    if validDomain && ( resource? ) && ( normalizedMethod? )
      trimmedDomain = domain.trim()
      key = storageKey identity
      _identity = activeStorage.get key
      if ( _identity? ) && ( Array.isArray _identity[ trimmedDomain ])
        bundles = _identity[ trimmedDomain ]
        { validBundles, changed } = pruneExpiredBundles bundles
        if changed
          if validBundles.length > 0
            _identity[ trimmedDomain ] = validBundles
          else
            delete _identity[ trimmedDomain ]
          persistIdentity activeStorage, key, _identity
        if validBundles.length > 0
          candidateQuery =
            resource: resource
            method: normalizedMethod
            bindings: query.bindings
          candidates = getCandidateRunes candidateQuery, validBundles
          match = bestMatch candidates, includeBound
          if match?
            credential:
              rune: match.rune
              nonce: match.nonce
            resources: collectResolverResources match.grantResolvers
          else
            undefined
        else
          undefined
      else
        undefined
    else
      undefined

  has = ( query, options = {}) ->
    ( lookup query, options )?

  hasGrant = ( rune, query = {}) ->
    queryIdentity = requireIdentity query?.identity
    if ( typeof rune == "string" ) && ( rune.trim().length > 0 )
      authorization = decodeAuthorization rune
      runeIdentity = requireIdentity authorization.identity,
        "Credential rune must bind a non-empty identity"
      if queryIdentity != runeIdentity
        throw new UnboundIdentityError "Query identity does not match rune"
      normalizedMethod = normalizeMethod query?.method
      sameDomain = ( typeof query?.domain == "string" ) &&
        ( typeof authorization.domain == "string" ) &&
        ( query.domain.trim() == authorization.domain.trim() )
      if ( checkExpiration authorization.expires ) &&
          sameDomain &&
          ( normalizedMethod? ) &&
          ( Array.isArray authorization.grants )
        authorization.grants.some ( grant ) ->
          hasResolvers = ( grant.resolvers?.length ? 0 ) > 0
          ( grantMatchesResource grant, query.resource ) &&
            ( grantHasMethod grant.methods, normalizedMethod ) &&
            ( bindingsMatch grant.bindings, query.bindings, hasResolvers )
      else
        false
    else
      false

  remove = ( details = {}, options = {}) ->
    identity = requireIdentity details?.identity
    activeStorage = resolveStorage options?.storage, baseStorage
    domain = details?.domain
    if ( typeof domain == "string" ) && ( domain.trim().length > 0 )
      trimmedDomain = domain.trim()
      key = storageKey identity
      _identity = activeStorage.get key
      if ( _identity? ) && ( Array.isArray _identity[ trimmedDomain ])
        updated = removeRune { rune: details.rune, nonce: details.nonce },
          _identity[ trimmedDomain ]
        if updated.length > 0
          _identity[ trimmedDomain ] = updated
        else
          delete _identity[ trimmedDomain ]
        persistIdentity activeStorage, key, _identity
      else
        null
    else
      null

  removeBound = ( details = {}, options = {}) ->
    identity = requireIdentity details?.identity
    activeStorage = resolveStorage options?.storage, baseStorage
    domain = details?.domain
    if ( typeof domain == "string" ) && ( domain.trim().length > 0 )
      trimmedDomain = domain.trim()
      key = storageKey identity
      _identity = activeStorage.get key
      if ( _identity? ) && ( Array.isArray _identity[ trimmedDomain ])
        updated = removeBoundRunes _identity[ trimmedDomain ]
        if updated.length > 0
          _identity[ trimmedDomain ] = updated
        else
          delete _identity[ trimmedDomain ]
        persistIdentity activeStorage, key, _identity
      else
        null
    else
      null

  clear = ( details = {}, options = {}) ->
    identity = requireIdentity details?.identity
    activeStorage = resolveStorage options?.storage, baseStorage
    key = storageKey identity
    domain = details?.domain
    if ( typeof domain == "string" ) && ( domain.trim().length > 0 )
      _identity = activeStorage.get key
      trimmedDomain = domain.trim()
      if ( _identity? ) && ( _identity[ trimmedDomain ]? )
        delete _identity[ trimmedDomain ]
        persistIdentity activeStorage, key, _identity
    else
      activeStorage.remove key
    null

  {
    store
    lookup
    has
    hasGrant
    remove
    removeBound
    clear
  }

defaultClient = createClient Storage
{ store, lookup, has, hasGrant, remove, removeBound, clear } = defaultClient

export {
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
}
