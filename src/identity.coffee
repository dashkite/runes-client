class UnboundIdentityError extends Error

  constructor: ( message = "Identity must be a non-empty bound string" ) ->
    super message
    @name = "UnboundIdentityError"

isValidIdentity = ( identity ) ->
  if typeof identity == "string"
    trimmed = identity.trim()
    ( trimmed.length > 0 ) && ( trimmed.toLowerCase() != "anonymous" )
  else
    false

requireIdentity = ( identity, message ) ->
  if !( isValidIdentity identity )
    throw new UnboundIdentityError message
  identity.trim()

storageKey = ( identity ) ->
  "runes:#{ requireIdentity identity }"

export {
  UnboundIdentityError
  isValidIdentity
  requireIdentity
  storageKey
}
